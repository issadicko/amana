import Combine
import CryptoKit
import Foundation
import LocalAuthentication

/// Le coffre ouvert ou fermé. Seul objet qui détient la clé et qui écrit le fichier.
@MainActor
public final class VaultStore: ObservableObject {
    public enum State { case missing, locked, unlocked }

    @Published public private(set) var state: State
    @Published public private(set) var data = VaultData()
    @Published public private(set) var hasTouchID = false

    public let folder: URL
    private let iterations: Int
    private var file: VaultFile?
    private var key: SymmetricKey?

    static let backupsKept = 10
    static let trashDays = 30.0
    static let logLimit = 500
    static let historyLimit = 10
    static let generatedLimit = 30

    public var fileURL: URL { folder.appendingPathComponent("coffre.amana") }
    public var backupsURL: URL { folder.appendingPathComponent("Sauvegardes", isDirectory: true) }

    public init(folder: URL, iterations: Int = VaultCrypto.defaultIterations) {
        self.folder = folder
        self.iterations = iterations
        state = FileManager.default.fileExists(atPath: folder.appendingPathComponent("coffre.amana").path) ? .locked : .missing
        hasTouchID = (try? readFile())?.touchID != nil
    }

    public var items: [Item] { data.items.filter { $0.deletedAt == nil } }
    public var trash: [Item] { data.items.filter { $0.deletedAt != nil } }
    public func item(_ id: UUID) -> Item? { data.items.first { $0.id == id } }

    // MARK: Ouvrir et fermer

    /// Crée le coffre et renvoie le code de secours. Ce code n'est enregistré nulle part.
    public func create(password: String) async throws -> String {
        guard state == .missing else { throw VaultError("Un coffre existe déjà.") }
        try Self.check(newPassword: password)
        let code = VaultCrypto.makeRecoveryCode(), payload = try Self.encoder.encode(VaultData()), iterations = iterations
        let (file, key) = try await Task.detached { try VaultCrypto.create(password: password, recoveryCode: code, payload: payload, iterations: iterations) }.value
        try write(file)
        self.file = file; self.key = key; data = VaultData(); state = .unlocked
        return code
    }

    public func unlock(password: String) async throws {
        let file = try readFile()
        try open(file, await Task.detached { try VaultCrypto.key(of: file, password: password) }.value)
    }

    public func unlock(recoveryCode: String) throws {
        let file = try readFile()
        try open(file, VaultCrypto.key(of: file, recoveryCode: recoveryCode))
    }

    public func unlockWithTouchID(_ context: LAContext) async throws {
        let file = try readFile()
        try open(file, await Task.detached { try VaultCrypto.keyWithTouchID(of: file, context: context) }.value)
    }

    private func open(_ file: VaultFile, _ key: SymmetricKey) throws {
        var data: VaultData
        do { data = try Self.decoder.decode(VaultData.self, from: VaultCrypto.payload(of: file, key: key)) } catch { throw VaultError.damaged }
        let limit = Date().addingTimeInterval(-Self.trashDays * 86_400)
        data.items.removeAll { ($0.deletedAt ?? .distantFuture) < limit }
        self.file = file; self.key = key; self.data = data
        hasTouchID = file.touchID != nil
        state = .unlocked
    }

    /// Oublie la clé et les données. Swift ne garantit pas l'effacement immédiat de chaque copie en mémoire.
    public func lock() {
        guard state == .unlocked else { return }
        key = nil; file = nil; data = VaultData(); state = .locked
    }

    // MARK: Modifier

    /// Applique le changement, écrit le fichier, puis publie. Si l'écriture échoue, rien ne change à l'écran.
    public func update(_ change: (inout VaultData) -> Void) throws {
        guard state == .unlocked, let key, var file else { throw VaultError.locked }
        var next = data
        change(&next)
        if next.log.count > Self.logLimit { next.log.removeFirst(next.log.count - Self.logLimit) }
        file.payload = try VaultCrypto.seal(Self.encoder.encode(next), key, "payload", file.id)
        try write(file)
        self.file = file
        data = next
    }

    /// Ajoute ou remplace un accès. Un ancien mot de passe rejoint l'historique de l'accès.
    public func save(_ item: Item, source: String = Product.name) throws {
        var item = item
        let old = self.item(item.id)
        if let old {
            if old.password != item.password {
                if !old.password.isEmpty { item.history.insert(.init(password: old.password, replacedAt: Date()), at: 0) }
                item.history = Array(item.history.prefix(Self.historyLimit))
                item.passwordChangedAt = Date()
            }
            item.updatedAt = Date()
        }
        try update { data in
            if let index = data.items.firstIndex(where: { $0.id == item.id }) { data.items[index] = item } else { data.items.append(item) }
            data.generated.removeAll { $0.password == item.password }
            data.log.append(LogEntry(action: old == nil ? .created : .updated, itemID: item.id, title: item.title, source: source))
        }
    }

    public func recordUse(_ id: UUID, _ action: LogEntry.Action, source: String = Product.name) throws {
        try update { data in
            guard let index = data.items.firstIndex(where: { $0.id == id }) else { return }
            data.items[index].lastUsedAt = Date()
            data.log.append(LogEntry(action: action, itemID: id, title: data.items[index].title, source: source))
        }
    }

    public func recordGenerated(_ password: String, for origin: String) throws {
        try update { $0.generated = Array(($0.generated + [GeneratedPassword(origin: origin, password: password)]).suffix(Self.generatedLimit)) }
    }

    /// Étend un accès à un autre site. Une adresse déjà couverte par la nouvelle est retirée.
    public func addSite(_ url: String, to id: UUID, source: String = Product.name) throws {
        guard var item = item(id) else { throw VaultError("Cet accès n'existe plus.") }
        item.urls = item.urls.filter { !SiteMatcher.matches(saved: url, page: $0) } + [url]
        try save(item, source: source)
    }

    /// Réunit des doublons dans un seul accès. Les autres vont à la corbeille : l'opération peut se défaire pendant 30 jours.
    public func merge(_ others: [Item], into item: Item) throws {
        var item = item
        for other in others {
            item.urls += other.urls.filter { !item.urls.contains($0) }
            item.tags += other.tags.filter { !item.tags.contains($0) }
            if item.totp.isEmpty { item.totp = other.totp }
            if !other.notes.isEmpty, other.notes != item.notes { item.notes += (item.notes.isEmpty ? "" : "\n\n") + other.notes }
            item.isFavorite = item.isFavorite || other.isFavorite
        }
        item.updatedAt = Date()
        let merged = item, ids = Set(others.map(\.id))
        try update { data in
            for index in data.items.indices {
                if data.items[index].id == merged.id { data.items[index] = merged }
                if ids.contains(data.items[index].id) { data.items[index].deletedAt = Date() }
            }
            data.log.append(LogEntry(action: .updated, itemID: merged.id, title: merged.title, source: Product.name))
        }
    }

    public func toggleFavorite(_ id: UUID) throws {
        try update { data in data.items.firstIndex { $0.id == id }.map { data.items[$0].isFavorite.toggle() } }
    }

    public func moveToTrash(_ id: UUID) throws {
        try update { data in
            guard let index = data.items.firstIndex(where: { $0.id == id }) else { return }
            data.items[index].deletedAt = Date()
            data.log.append(LogEntry(action: .deleted, itemID: id, title: data.items[index].title, source: Product.name))
        }
    }

    public func restore(_ id: UUID) throws {
        try update { data in data.items.firstIndex { $0.id == id }.map { data.items[$0].deletedAt = nil } }
    }

    public func deleteForever(_ id: UUID) throws { try update { $0.items.removeAll { $0.id == id } } }

    /// Ajoute des accès importés. Ignore ceux qui existent déjà et renvoie le nombre d'ajouts.
    public func importItems(_ new: [Item]) throws -> Int {
        func signature(_ item: Item) -> [String] { [item.urls.first.flatMap(SiteMatcher.host) ?? item.title, item.username, item.password] }
        var seen = Set(items.map(signature))
        let added = new.filter { seen.insert(signature($0)).inserted }
        try update { $0.items += added }
        return added.count
    }

    public func approve(_ browser: Browser) throws {
        try update { data in
            data.browsers.removeAll { $0.id == browser.id }
            data.browsers.append(browser)
            data.log.append(LogEntry(action: .browserApproved, title: browser.name, source: Product.name))
        }
    }

    public func revoke(_ browser: Browser) throws {
        try update { data in
            data.browsers.removeAll { $0.id == browser.id }
            data.log.append(LogEntry(action: .browserRevoked, title: browser.name, source: Product.name))
        }
    }

    // MARK: Moyens d'accès

    /// Remplace le mot de passe maître et le code de secours. La clé du coffre change aussi :
    /// connaître l'ancien mot de passe et l'ancien fichier ne donne donc rien sur les données futures.
    public func changePassword(to new: String) async throws -> String {
        guard state == .unlocked, let old = file else { throw VaultError.locked }
        try Self.check(newPassword: new)
        let code = VaultCrypto.makeRecoveryCode(), iterations = iterations
        let (created, newKey) = try await Task.detached { try VaultCrypto.create(password: new, recoveryCode: code, payload: Data(), iterations: iterations) }.value
        // Le coffre a pu se verrouiller ou changer pendant la dérivation : on chiffre l'état actuel, pas celui d'avant.
        guard state == .unlocked else { throw VaultError.locked }
        var file = created
        file.payload = try VaultCrypto.seal(Self.encoder.encode(data), newKey, "payload", file.id)
        if let touchID = old.touchID { file.touchID = try? VaultCrypto.rewrap(touchID, newKey, file.id) }
        try write(file)
        self.file = file; key = newKey; hasTouchID = file.touchID != nil
        return code
    }

    public func verify(password: String) async -> Bool {
        guard let file else { return false }
        return await Task.detached { (try? VaultCrypto.key(of: file, password: password)) != nil }.value
    }

    public func setTouchID(_ enabled: Bool) throws {
        guard state == .unlocked, let key, var file else { throw VaultError.locked }
        file.touchID = enabled ? try VaultCrypto.enrollTouchID(key, file.id) : nil
        try write(file)
        self.file = file; hasTouchID = enabled
    }

    public static func check(newPassword: String) throws {
        guard newPassword.count >= 12 else { throw VaultError("Choisis au moins 12 caractères.") }
        guard Strength.bits(newPassword) >= 50 else { throw VaultError("Ce mot de passe est trop facile à deviner. Assemble plutôt plusieurs mots sans lien entre eux.") }
    }

    // MARK: Fichier

    private static let encoder: JSONEncoder = { let e = JSONEncoder(); e.outputFormatting = .sortedKeys; return e }()
    private static let decoder = JSONDecoder()

    private func readFile() throws -> VaultFile {
        guard let raw = try? Data(contentsOf: fileURL) else { throw VaultError("Le fichier du coffre est introuvable.") }
        guard let file = try? Self.decoder.decode(VaultFile.self, from: raw) else { throw VaultError.damaged }
        guard file.format == 1 else { throw VaultError("Ce coffre vient d'une version plus récente d'\(Product.name).") }
        return file
    }

    private func write(_ file: VaultFile) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try backUp()
        // Écrit à côté puis renomme : une coupure de courant laisse l'ancien fichier intact.
        let temporary = folder.appendingPathComponent(".coffre-\(UUID().uuidString)")
        defer { try? manager.removeItem(at: temporary) }
        guard manager.createFile(atPath: temporary.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw VaultError("Impossible d'écrire dans le dossier du coffre.")
        }
        let handle = try FileHandle(forWritingTo: temporary)
        try handle.write(contentsOf: Self.encoder.encode(file))
        try handle.synchronize()
        try handle.close()
        guard rename(temporary.path, fileURL.path) == 0 else { throw VaultError("Impossible de remplacer le fichier du coffre (erreur \(errno)).") }
    }

    /// Copie le fichier une fois par jour, avant la première écriture. Garde les dix dernières copies.
    private func backUp() throws {
        let manager = FileManager.default
        guard manager.fileExists(atPath: fileURL.path) else { return }
        let day = Date().formatted(.iso8601.year().month().day())
        let target = backupsURL.appendingPathComponent("coffre-\(day).amana")
        guard !manager.fileExists(atPath: target.path) else { return }
        try manager.createDirectory(at: backupsURL, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try manager.copyItem(at: fileURL, to: target)
        let copies = try manager.contentsOfDirectory(atPath: backupsURL.path).filter { $0.hasPrefix("coffre-") }.sorted()
        for name in copies.dropLast(Self.backupsKept) { try manager.removeItem(at: backupsURL.appendingPathComponent(name)) }
    }
}
