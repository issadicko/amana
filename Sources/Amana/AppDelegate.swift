import AppKit
import Combine
import SwiftUI
import AmanaCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    private let model = AppModel()
    private lazy var panel = QuickPanelController(model: model)
    private lazy var savePrompt = SavePromptController(model: model)
    private lazy var phishingAlert = PhishingAlertController(model: model)
    private lazy var bridge = Bridge(store: model.store)
    private var server: BridgeServer?
    private lazy var agent = SSHAgentController(model: model)
    private var statusItem: NSStatusItem!
    private var mainWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var isAskingApproval = false
    private var subscriptions = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.showWindow = { [weak self] in self?.showMainWindow() }
        model.showSettings = { [weak self] in self?.showSettings() }
        NSApp.mainMenu = makeMainMenu()
        makeStatusItem()
        startBridge()
        agent.showVault = { [weak self] in
            guard let self else { return false }
            let wasHidden = mainWindow?.isVisible != true
            showMainWindow()
            return wasHidden
        }
        agent.hideVault = { [weak self] in self?.mainWindow?.close() }

        let preferences = Preferences.shared
        preferences.$shortcut.sink { [weak self] in self?.register($0) }.store(in: &subscriptions)
        preferences.$appearance.sink {
            NSApp.appearance = $0 == "dark" ? NSAppearance(named: .darkAqua) : $0 == "light" ? NSAppearance(named: .aqua) : nil
        }.store(in: &subscriptions)
        model.store.$state.sink { [weak self] in
            self?.statusItem.button?.image = Self.statusImage(open: $0 == .unlocked)
            if $0 != .unlocked { self?.panel.close(); self?.savePrompt.close(); self?.phishingAlert.close() }
        }.store(in: &subscriptions)
        preferences.$runsSSHAgent.sink { [weak self] in self?.agent.setRunning($0) }.store(in: &subscriptions)
        BrowserLink.refresh()
        if model.store.state == .missing { showMainWindow() }
        #if DEBUG
        // Essais automatisés : ouvre un coffre fictif sans saisie. Ce code n'existe pas dans la version publiée.
        let environment = ProcessInfo.processInfo.environment
        if environment["AMANA_DATA_DIR"] != nil, let password = environment["AMANA_DEMO_PASSWORD"] {
            if environment["AMANA_DEMO_SSH"] != nil { agent.setRunning(true) }
            Task {
                if let delay = environment["AMANA_DEMO_DELAY"].flatMap(Double.init) { try? await Task.sleep(for: .seconds(delay)) }
                try? await model.store.unlock(password: password)
                if let title = environment["AMANA_DEMO_SHOW"] { showMainWindow(); model.selection = model.store.items.first { $0.title == title }?.id }
                switch environment["AMANA_DEMO_OPEN"] {
                case "settings": showSettings(tab: "ssh")
                case "editor": model.draft = model.selection.flatMap(model.store.item)
                default: break
                }
            }
        }
        #endif
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.clearClipboard()
        server?.stop()
        agent.setRunning(false)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showMainWindow()
        return false
    }

    private func register(_ combo: KeyCombo) {
        let accepted = HotKeyCenter.shared.register(id: 1, combo: combo) { [weak self] in self?.togglePanel() }
        guard !accepted else { return }
        // Reporté : cette fonction s'exécute pendant une mise à jour de l'interface.
        DispatchQueue.main.async { [weak self] in
            self?.model.alert = "Le raccourci \(combo.label) est déjà pris. Choisis-en un autre dans les réglages."
        }
    }

    // MARK: Extension

    private func startBridge() {
        bridge.showWindow = { [weak self] id in
            if let id { self?.model.section = .all; self?.model.query = ""; self?.model.selection = id }
            self?.showMainWindow()
        }
        bridge.copy = { [weak self] in self?.model.copy($0) }
        bridge.rules = { Preferences.shared.rules }
        bridge.checksSites = { Preferences.shared.checksSites }
        bridge.warnMisplaced = { [weak self] in self?.phishingAlert.show($0, on: $1) }
        bridge.suggestsInPages = { Preferences.shared.suggestsInPages }
        // Reporté : la réponse part vers Chrome avant l'ouverture de la fenêtre.
        bridge.requestApproval = { [weak self] browser in DispatchQueue.main.async { self?.askApproval(browser) } }
        bridge.proposeSave = { [weak self] capture, browser in
            if Preferences.shared.offersToSave { self?.savePrompt.show(capture, browser) }
        }
        do { server = try BridgeServer { [weak self] request, browser in self?.bridge.handle(request, from: browser) ?? .failure("failed", "Arrêt en cours.") } } catch {
            model.alert = "L'extension ne pourra pas se connecter : \(error.localizedDescription)"
        }
    }

    private func askApproval(_ browser: Browser) {
        guard !isAskingApproval else { return }
        isAskingApproval = true
        defer { isAskingApproval = false }
        let alert = NSAlert()
        alert.messageText = "Autoriser \(browser.name) à utiliser le coffre ?"
        alert.informativeText = browser.isSigned
            ? "L'extension pourra chercher tes accès et remplir les sites enregistrés tant que le coffre est ouvert. Tu peux retirer cette autorisation dans les réglages."
            : "Attention : ce navigateur n'est pas signé par un éditeur connu d'Apple. N'accepte que si tu viens d'ouvrir l'extension toi-même et que tu sais d'où vient ce navigateur."
        alert.alertStyle = browser.isSigned ? .informational : .critical
        alert.addButton(withTitle: "Refuser")
        alert.addButton(withTitle: "Autoriser")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertSecondButtonReturn { model.attempt { try model.store.approve(browser) } }
    }

    // MARK: Barre de menus

    private static func statusImage(open: Bool) -> NSImage? {
        let image = NSImage(systemSymbolName: open ? "lock.open.fill" : "lock.fill", accessibilityDescription: "\(Product.name), \(open ? "ouvert" : "verrouillé")")
        image?.isTemplate = true
        return image
    }

    private func makeStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        guard let button = statusItem.button else { return }
        button.toolTip = Product.name
        button.target = self
        button.action = #selector(statusClicked)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    @objc private func statusClicked() {
        let event = NSApp.currentEvent
        guard event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true else { togglePanel(); return }
        let menu = NSMenu()
        menu.addItem(item("Chercher un accès", #selector(togglePanel)))
        menu.addItem(item("Ouvrir la fenêtre", #selector(openWindow)))
        menu.addItem(item("Verrouiller", #selector(lock)))
        menu.addItem(.separator())
        menu.addItem(item("Réglages…", #selector(openSettings), ","))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quitter \(Product.name)", action: #selector(NSApplication.terminate), keyEquivalent: "q"))
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        // Sans cette ligne, le clic gauche ouvrirait aussi le menu.
        statusItem.menu = nil
    }

    private func item(_ title: String, _ action: Selector, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.target = self
        return item
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(lock), #selector(newItem): model.store.state == .unlocked
        default: true
        }
    }

    @objc private func togglePanel() { if model.store.state == .unlocked { panel.toggle() } else { showMainWindow() } }
    @objc private func openWindow() { showMainWindow() }
    @objc private func openSettings() { showSettings() }
    @objc private func lock() { model.store.lock() }
    @objc private func newItem() { showMainWindow(); model.newItem() }

    // MARK: Fenêtres

    private func present(_ window: NSWindow) {
        // L'app n'apparaît dans le Dock que si une de ses fenêtres est ouverte.
        NSApp.setActivationPolicy(.regular)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func showMainWindow() {
        if mainWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1060, height: 660),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            window.title = Product.name
            window.toolbarStyle = .unified
            window.contentViewController = NSHostingController(rootView: RootView(model: model, store: model.store))
            window.setContentSize(NSSize(width: 1060, height: 660))
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            window.setFrameAutosaveName("main")
            mainWindow = window
        }
        present(mainWindow!)
    }

    private func showSettings(tab: String = "general") {
        if settingsWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model, store: model.store, tab: tab)))
            window.title = "Réglages d'\(Product.name)"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            settingsWindow = window
        }
        present(settingsWindow!)
    }

    func windowWillClose(_ notification: Notification) {
        let closing = notification.object as? NSWindow
        if closing === mainWindow { agent.vaultWindowClosed() }
        let others = [mainWindow, settingsWindow].compactMap { $0 }.filter { $0 !== closing && ($0.isVisible || $0.isMiniaturized) }
        if others.isEmpty { NSApp.setActivationPolicy(.accessory) }
    }

    // MARK: Menu principal

    /// Sans menu Édition, ⌘C et ⌘V ne marchent dans aucun champ de texte.
    private func makeMainMenu() -> NSMenu {
        let main = NSMenu()
        func submenu(_ title: String, _ items: [NSMenuItem]) {
            let holder = NSMenuItem(), menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            holder.submenu = menu
            main.addItem(holder)
            if title == "Fenêtre" { NSApp.windowsMenu = menu }
        }
        func system(_ title: String, _ action: Selector, _ key: String, _ modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            return item
        }
        submenu(Product.name, [
            system("À propos d'\(Product.name)", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), ""), .separator(),
            item("Réglages…", #selector(openSettings), ","), .separator(), item("Verrouiller", #selector(lock), "l"), .separator(),
            system("Masquer \(Product.name)", #selector(NSApplication.hide(_:)), "h"), system("Quitter \(Product.name)", #selector(NSApplication.terminate(_:)), "q"),
        ])
        submenu("Fichier", [item("Nouvel accès", #selector(newItem), "n")])
        submenu("Édition", [
            system("Annuler", Selector(("undo:")), "z"), system("Rétablir", Selector(("redo:")), "z", [.command, .shift]), .separator(),
            system("Couper", #selector(NSText.cut(_:)), "x"), system("Copier", #selector(NSText.copy(_:)), "c"),
            system("Coller", #selector(NSText.paste(_:)), "v"), system("Tout sélectionner", #selector(NSText.selectAll(_:)), "a"),
        ])
        submenu("Fenêtre", [
            system("Fermer", #selector(NSWindow.performClose(_:)), "w"), system("Placer dans le Dock", #selector(NSWindow.performMiniaturize(_:)), "m"),
            system("Plein écran", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]), .separator(),
            item("Fenêtre principale", #selector(openWindow), "0"), item("Recherche rapide", #selector(togglePanel), "1"),
        ])
        return main
    }
}
