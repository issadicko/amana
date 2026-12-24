import AppKit
import Combine
import LocalAuthentication
import UniformTypeIdentifiers
import AmanaCore

@MainActor
final class AppModel: ObservableObject {
    enum Section: Hashable {
        case all, favorites, issues, generated, log, trash
        case kind(Item.Kind), environment(Item.Environment), tag(String)
    }

    let store = VaultStore(folder: Product.dataFolder)
    @Published var section: Section? = .all { didSet { if section != oldValue { selection = nil } } }
    @Published var selection: UUID?
    @Published var query = ""
    /// Accès ouvert dans l'éditeur. La copie de travail vit ici, pas dans le coffre.
    @Published var draft: Item?
    /// Code affiché une seule fois, juste après sa création.
    @Published var recoveryCode: String?
    /// L'utilisateur est entré avec le code de secours : il doit choisir un nouveau mot de passe.
    @Published var mustChangePassword = false
    @Published var alert: String?
    private(set) var issues: [UUID: [Issue]] = [:]

    var showWindow: () -> Void = {}
    var showSettings: () -> Void = {}
    private var subscriptions = Set<AnyCancellable>()
    private var timer: Timer?
    /// Remplacé dans les tests, pour ne pas toucher au presse-papiers de l'utilisateur.
    var pasteboard = NSPasteboard.general
    private var clipboardCount: Int?
    private var clearTask: Task<Void, Never>?

    init() {
        store.$data.sink { [weak self] data in
            self?.issues = Issue.find(in: data.items.filter { $0.deletedAt == nil })
            self?.objectWillChange.send()
        }.store(in: &subscriptions)
        store.$state.removeDuplicates().sink { [weak self] state in
            guard state == .locked else { return }
            self?.forgetSecrets()
        }.store(in: &subscriptions)
        watchForLock()
    }

    // MARK: Verrouillage

    private func forgetSecrets() {
        draft = nil; recoveryCode = nil; mustChangePassword = false; selection = nil; query = ""; section = .all
    }

    private func watchForLock() {
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            workspace.publisher(for: name).sink { [weak self] _ in self?.store.lock() }.store(in: &subscriptions)
        }
        DistributedNotificationCenter.default().publisher(for: Notification.Name("com.apple.screenIsLocked")).receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.store.lock() }.store(in: &subscriptions)
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.store.state == .unlocked else { return }
                let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
                if idle >= Double(Preferences.shared.lockAfter * 60) { self.store.lock() }
            }
        }
    }

    // MARK: Actions

    /// Exécute une action sur le coffre et montre son erreur.
    func attempt(_ action: () throws -> Void) {
        do { try action() } catch { alert = error.localizedDescription }
    }

    func items(in section: Section?) -> [Item] {
        let items = store.items
        let found: [Item] = switch section {
        case .favorites: items.filter(\.isFavorite)
        case .issues: items.filter { issues[$0.id] != nil }
        case .trash: store.trash
        case .kind(let kind): items.filter { $0.kind == kind }
        case .environment(let environment): items.filter { $0.environment == environment }
        case .tag(let tag): items.filter { $0.tags.contains(tag) }
        default: items
        }
        return found.filter { query.isEmpty || $0.matches(query) }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    func newItem() {
        var item = Item()
        if case .kind(let kind) = section { item.kind = kind }
        if case .environment(let environment) = section { item.environment = environment }
        if case .tag(let tag) = section { item.tags = [tag] }
        draft = item
    }

    func save(_ item: Item) {
        attempt {
            try store.save(item)
            draft = nil
            if !items(in: section).contains(where: { $0.id == item.id }) { section = .all; query = "" }
            selection = item.id
        }
    }

    func copyPassword(_ item: Item) {
        copy(item.password)
        attempt { try store.recordUse(item.id, .copied) }
    }

    /// Copie marquée confidentielle (convention nspasteboard.org) : Devox et les autres historiques l'ignorent.
    func copy(_ text: String, isSecret: Bool = true) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        clearTask?.cancel()
        guard isSecret else { clipboardCount = nil; return }
        pasteboard.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        clipboardCount = pasteboard.changeCount
        let delay = Preferences.shared.clearAfter
        guard delay > 0 else { return }
        clearTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            if !Task.isCancelled { self?.clearClipboard() }
        }
    }

    /// N'efface que notre copie. Si l'utilisateur a copié autre chose entre-temps, rien ne bouge.
    func clearClipboard() {
        if let clipboardCount, pasteboard.changeCount == clipboardCount { pasteboard.clearContents() }
        clipboardCount = nil
    }

    // MARK: Import et export

    func importCSV() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.message = "Choisis l'export CSV de Chrome, Firefox, Safari, Bitwarden ou 1Password."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        attempt {
            guard let text = (try? String(contentsOf: url, encoding: .utf8)) ?? (try? String(contentsOf: url, encoding: .isoLatin1)) else { throw VaultError("Ce fichier n'est pas un texte lisible.") }
            let found = try CSV.items(from: text), added = try store.importItems(found)
            let skipped = found.count - added
            alert = "\(added) accès importés." + (skipped > 0 ? " \(skipped) existaient déjà." : "")
                + "\n\nSupprime maintenant le fichier « \(url.lastPathComponent) » et vide la corbeille : il contient tes mots de passe en clair."
        }
    }

    func exportCSV() {
        let warning = NSAlert()
        warning.alertStyle = .warning
        warning.messageText = "Exporter tous les mots de passe en clair ?"
        warning.informativeText = "Toute personne ou app qui ouvre ce fichier lira tes mots de passe. Supprime-le dès que tu n'en as plus besoin."
        warning.addButton(withTitle: "Annuler")
        warning.addButton(withTitle: "Exporter en clair")
        guard warning.runModal() == .alertSecondButtonReturn else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "\(Product.name).csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        attempt {
            guard store.state == .unlocked else { throw VaultError.locked }
            try Data(CSV.export(store.items).utf8).write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
    }

    func saveRecoveryCode(_ code: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Code de secours \(Product.name).txt"
        panel.message = "Range ce fichier ailleurs que sur ce Mac : clé USB, impression, coffre physique."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        attempt { try Data("Code de secours \(Product.name)\n\n\(code)\n\nCe code ouvre le coffre sans le mot de passe maître. Ne le donne à personne.\n".utf8).write(to: url) }
    }
}
