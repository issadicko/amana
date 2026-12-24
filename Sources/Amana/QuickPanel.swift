import AppKit
import Carbon.HIToolbox
import SwiftUI
import AmanaCore

@MainActor
final class QuickPanelModel: ObservableObject {
    @Published var query = "" { didSet { if query != oldValue { selection = 0 } } }
    @Published var selection = 0
    /// Change à chaque ouverture, pour redonner le focus au champ de recherche.
    @Published var opening = 0
    let store: VaultStore
    init(store: VaultStore) { self.store = store }

    /// Sans recherche : les favoris, puis les derniers utilisés.
    var items: [Item] {
        store.items.filter { query.isEmpty || $0.matches(query) }.sorted {
            if query.isEmpty, $0.isFavorite != $1.isFavorite { return $0.isFavorite }
            let a = $0.lastUsedAt ?? .distantPast, b = $1.lastUsedAt ?? .distantPast
            return a == b ? $0.title.localizedStandardCompare($1.title) == .orderedAscending : a > b
        }
    }
    var selected: Item? { items.indices.contains(selection) ? items[selection] : nil }
}

private final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// Panneau flottant ouvert par raccourci. Il ne prend pas la place de l'app active, donc ⌘V arrive au bon endroit.
@MainActor
final class QuickPanelController: NSObject, NSWindowDelegate {
    private let model: AppModel
    private let state: QuickPanelModel
    private let panel: KeyPanel
    private var monitor: Any?
    static let size = NSSize(width: 560, height: 420)

    init(model: AppModel) {
        self.model = model
        state = QuickPanelModel(store: model.store)
        panel = KeyPanel(contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.nonactivatingPanel, .fullSizeContentView, .borderless], backing: .buffered, defer: false)
        super.init()
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.animationBehavior = .utilityWindow
        panel.title = "Recherche rapide"
        panel.delegate = self
        panel.contentView = NSHostingView(rootView: QuickPanelView(state: state, store: model.store) { [weak self] in self?.copyPassword() })
    }

    func toggle() { panel.isVisible ? close() : show() }

    private func show() {
        state.query = ""; state.selection = 0; state.opening += 1
        let mouse = NSEvent.mouseLocation
        if let frame = (NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main)?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: frame.midX - Self.size.width / 2, y: frame.midY - Self.size.height / 2 + frame.height * 0.08))
        }
        panel.makeKeyAndOrderFront(nil)
        if monitor == nil {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                MainActor.assumeIsolated { self?.handle(event) ?? false } ? nil : event
            }
        }
    }

    func close() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        panel.orderOut(nil)
    }

    func windowDidResignKey(_ notification: Notification) { close() }

    /// Renvoie `true` si le panneau a traité la touche.
    private func handle(_ event: NSEvent) -> Bool {
        guard event.window === panel else { return false }
        // Une saisie en cours (accent composé, japonais) garde ses touches.
        if let editor = panel.firstResponder as? NSTextView, editor.hasMarkedText() { return false }
        let flags = event.modifierFlags
        switch Int(event.keyCode) {
        case kVK_Escape: if state.query.isEmpty { close() } else { state.query = "" }
        case kVK_UpArrow: state.selection = max(state.selection - 1, 0)
        case kVK_DownArrow: state.selection = min(state.selection + 1, max(state.items.count - 1, 0))
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if flags.contains(.shift) { copy(\.username, "Identifiant copié") }
            else if flags.contains(.option) { copyCode() }
            else if flags.contains(.command) { openSelected() }
            else { copyPassword() }
        default: return false
        }
        return true
    }

    private func copy(_ path: KeyPath<Item, String>, _ message: String) {
        guard let text = state.selected?[keyPath: path], !text.isEmpty else { NSSound.beep(); return }
        model.copy(text, isSecret: false)
        close(); Toast.shared.show(message)
    }

    private func copyPassword() {
        guard let item = state.selected else { return }
        // Une note n'a pas de mot de passe : on l'ouvre.
        guard !item.password.isEmpty else { openSelected(); return }
        model.copyPassword(item)
        let delay = Preferences.shared.clearAfter
        close(); Toast.shared.show(delay > 0 ? "\(item.kind.passwordLabel) copié\(item.kind == .apiKey ? "e" : ""), effacé\(item.kind == .apiKey ? "e" : "") dans \(delay) s" : "Copié")
    }

    private func copyCode() {
        guard let totp = state.selected.flatMap({ TOTP($0.totp) }) else { NSSound.beep(); return }
        model.copy(totp.code())
        close(); Toast.shared.show("Code copié")
    }

    private func openSelected() {
        guard let item = state.selected else { return }
        close()
        model.section = .all; model.query = ""; model.selection = item.id
        model.showWindow()
    }
}

private struct QuickPanelView: View {
    @ObservedObject var state: QuickPanelModel
    @ObservedObject var store: VaultStore
    let activate: () -> Void
    @FocusState private var isFocused: Bool

    var body: some View {
        let items = state.items
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Chercher un accès", text: $state.query).textFieldStyle(.plain).font(.title3).focused($isFocused)
            }.padding(.horizontal, 16).frame(height: 52)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            row(item, isSelected: index == state.selection).id(item.id)
                                .onTapGesture { state.selection = index; activate() }
                        }
                    }.padding(8)
                }
                .onChange(of: state.selection) { if let id = state.selected?.id { proxy.scrollTo(id) } }
            }
            .overlay { if items.isEmpty { Text("Aucun accès trouvé").foregroundStyle(.secondary) } }
            Divider()
            HStack(spacing: 14) {
                hint("↩", "Mot de passe"); hint("⇧↩", "Identifiant"); hint("⌥↩", "Code"); hint("⌘↩", "Ouvrir")
                Spacer()
            }.padding(.horizontal, 16).frame(height: 36)
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.separator) }
        .onChange(of: state.opening, initial: true) { isFocused = true }
    }

    private func hint(_ key: String, _ text: String) -> some View {
        HStack(spacing: 5) { KeyCap(key); Text(text).font(.caption).foregroundStyle(.secondary) }
    }

    private func row(_ item: Item, isSelected: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: item.kind.symbol).frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).lineLimit(1)
                Text(item.subtitle).font(.callout).opacity(0.75).lineLimit(1)
            }
            Spacer()
            if item.isFavorite { Image(systemName: "star.fill").font(.caption).opacity(0.6).accessibilityLabel("Favori") }
            if isSelected { if item.environment != .none { Text(item.environment.title).font(.caption.weight(.medium)) } } else { EnvironmentBadge(environment: item.environment) }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .foregroundStyle(isSelected ? AnyShapeStyle(Theme.onAccent) : AnyShapeStyle(.primary))
        .background(isSelected ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine).accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}
