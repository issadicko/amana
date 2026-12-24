import Foundation

public struct BridgeRequest: Codable {
    public var type: String
    public var url: String?
    public var id: UUID?
    public var query: String?
    public var field: String?
    public var title: String?
    public var username: String?
    public var password: String?
    /// Ancien mot de passe, tapé dans un formulaire de changement. Il désigne le compte à mettre à jour.
    public var current: String?
    /// Longueur maximale acceptée par le champ de la page.
    public var limit: Int?
    public init(type: String, url: String? = nil, id: UUID? = nil, query: String? = nil, field: String? = nil, title: String? = nil,
                username: String? = nil, password: String? = nil, current: String? = nil, limit: Int? = nil) {
        self.type = type; self.url = url; self.id = id; self.query = query; self.field = field; self.title = title
        self.username = username; self.password = password; self.current = current; self.limit = limit
    }
}

public struct BridgeResponse: Codable, Equatable {
    /// Résumé d'un accès, sans aucun secret.
    public struct Summary: Codable, Equatable {
        public var id: UUID
        public var title: String
        public var subtitle: String
        public var kind: String
        public var environment: String
        public var hasPassword: Bool
        public var hasCode: Bool
        public var url: String?
    }
    public var ok = true
    /// Code stable lu par l'extension : `locked`, `missing`, `approval`, `off`, `not_running`, `denied` ou `failed`.
    public var error: String?
    public var message: String?
    public var items: [Summary]?
    public var username: String?
    public var password: String?
    public var code: String?
    /// Vrai si le mot de passe tapé appartient à un autre site.
    public var isMisplaced: Bool?

    public init() {}
    public static func failure(_ error: String, _ message: String) -> BridgeResponse {
        var response = BridgeResponse()
        response.ok = false; response.error = error; response.message = message
        return response
    }
}

/// Identifiants qu'un formulaire vient d'envoyer, et que l'app propose d'enregistrer.
public struct Capture: Equatable {
    public var origin: String
    public var username: String
    public var password: String
    /// Accès existant dont le mot de passe a changé.
    public var existing: Item?
    /// Accès d'un autre sous-domaine avec le même identifiant et le même mot de passe.
    public var shared: Item?

    /// Vrai si l'accès existant sert aussi ailleurs. Le mot de passe tapé ici peut alors être celui d'un compte à part.
    public var servesOtherSites: Bool {
        guard let existing else { return false }
        return existing.urls.contains { SiteMatcher.host($0) != SiteMatcher.host(origin) }
    }
}

/// Répond à l'extension. L'extension ne reçoit un mot de passe que pour l'adresse enregistrée dans l'accès.
@MainActor
public final class Bridge {
    private let store: VaultStore
    public var showWindow: (UUID?) -> Void = { _ in }
    public var requestApproval: (Browser) -> Void = { _ in }
    public var warnMisplaced: (Item, String) -> Void = { _, _ in }
    /// Réglage « Alerter si un mot de passe est tapé sur un autre site ».
    public var checksSites: () -> Bool = { true }
    public var proposeSave: (Capture, Browser) -> Void = { _, _ in }
    public var copy: (String) -> Void = { _ in }
    public var rules: () -> PasswordRules = { PasswordRules() }
    /// Réglage « Proposer directement dans les champs ».
    public var suggestsInPages: () -> Bool = { true }

    public init(store: VaultStore) { self.store = store }

    public func handle(_ request: BridgeRequest, from browser: Browser) -> BridgeResponse {
        if request.type == "unlock" { showWindow(nil); return BridgeResponse() }
        switch store.state {
        case .missing: return .failure("missing", "Crée d'abord ton coffre dans \(Product.name).")
        case .locked: return .failure("locked", "Le coffre est verrouillé.")
        case .unlocked: break
        }
        guard store.data.browsers.contains(where: { $0.id == browser.id }) else {
            // Une page ne doit pas pouvoir faire surgir la demande : seule l'ouverture du menu de l'extension, qui envoie « status », la déclenche.
            if request.type == "status" { requestApproval(browser) }
            return .failure("approval", "Autorise ce navigateur dans \(Product.name).")
        }
        do { return try answer(request, browser) } catch { return .failure("failed", error.localizedDescription) }
    }

    private func answer(_ request: BridgeRequest, _ browser: Browser) throws -> BridgeResponse {
        var response = BridgeResponse()
        switch request.type {
        case "status", "poll": break
        case "lock": store.lock()
        case "open": showWindow(request.id)
        case "suggest":
            guard suggestsInPages() else { return .failure("off", "Les propositions dans les champs sont désactivées.") }
            guard let url = request.url else { return .failure("denied", "Adresse manquante.") }
            response.items = SiteMatcher.items(for: url, in: store.items).map(summary)
        case "matches":
            guard let url = request.url else { return .failure("denied", "Adresse manquante.") }
            response.items = SiteMatcher.items(for: url, in: store.items).map(summary)
        case "search":
            let query = request.query ?? ""
            response.items = store.items.filter { $0.matches(query) }
                .sorted { ($0.lastUsedAt ?? .distantPast, $1.title) > ($1.lastUsedAt ?? .distantPast, $0.title) }.prefix(40).map(summary)
        case "credentials", "code":
            guard let item = request.id.flatMap(store.item), let url = request.url, SiteMatcher.matches(item, page: url) else {
                return .failure("denied", "Cet accès n'est pas enregistré pour ce site.")
            }
            if request.type == "code" {
                guard let totp = TOTP(item.totp) else { return .failure("denied", "Cet accès n'a pas de code à usage unique.") }
                response.code = totp.code()
            } else {
                response.username = item.username
                response.password = item.password
            }
            try store.recordUse(item.id, .filled, source: "\(browser.name), \(SiteMatcher.host(url) ?? url)")
        case "check", "recheck":
            guard let url = request.url, let password = request.password else { return .failure("denied", "Demande incomplète.") }
            let owner = misplacedOwner(of: password, on: url)
            response.isMisplaced = owner != nil
            // « recheck » demande si l'utilisateur a répondu entre-temps, sans rouvrir l'alerte.
            if let owner, request.type == "check", let host = SiteMatcher.host(url) { warnMisplaced(owner, host) }
        case "autofill":
            guard let url = request.url, let item = SiteMatcher.automaticItem(for: url, in: store.items) else { return .failure("denied", "Aucun remplissage automatique ici.") }
            response.username = item.username
            response.password = item.password
            // Une page rechargée dix fois ne doit pas remplir le journal.
            let last = store.data.log.last { $0.itemID == item.id && $0.action == .filled }
            if last.map({ Date().timeIntervalSince($0.date) > 600 }) ?? true {
                try store.recordUse(item.id, .filled, source: "\(browser.name), \(SiteMatcher.host(url) ?? url), automatique")
            }
        case "copy":
            // L'app copie elle-même : le secret ne passe pas par le navigateur.
            guard let item = request.id.flatMap(store.item), item.deletedAt == nil else { return .failure("denied", "Accès introuvable.") }
            switch request.field {
            case "username": copy(item.username)
            case "code":
                guard let totp = TOTP(item.totp) else { return .failure("denied", "Cet accès n'a pas de code à usage unique.") }
                copy(totp.code())
            case "password":
                copy(item.password)
                try store.recordUse(item.id, .copied, source: browser.name)
            default: return .failure("denied", "Champ inconnu.")
            }
        case "generate":
            var rules = rules()
            if let limit = request.limit {
                guard limit >= 8 else { return .failure("denied", "Ce site accepte moins de 8 caractères. Choisis le mot de passe toi-même.") }
                // Une phrase coupée perdrait sa solidité : on repasse à des caractères.
                if rules.mode == .words, rules.words * 12 > limit { rules.mode = .characters }
                rules.length = min(rules.length, limit)
            }
            let password = rules.generate()
            // Avec une adresse, le mot de passe part dans une page : on en garde une copie avant de répondre.
            if let origin = request.url.flatMap(SiteMatcher.origin) { try store.recordGenerated(password, for: origin) }
            response.password = password
        case "create":
            guard let origin = request.url.flatMap(SiteMatcher.origin), let password = request.password, !password.isEmpty else {
                return .failure("denied", "Il manque l'adresse ou le mot de passe.")
            }
            let title = request.title?.trimmingCharacters(in: .whitespaces) ?? ""
            let item = Item(title: title.isEmpty ? SiteMatcher.host(origin)! : title, username: request.username ?? "", password: password, urls: [origin])
            try store.save(item, source: browser.name)
            response.items = [summary(item)]
        case "capture": capture(request, browser)
        default: return .failure("denied", "Demande inconnue : \(request.type)")
        }
        return response
    }

    private func misplacedOwner(of password: String, on page: String) -> Item? {
        guard checksSites(), let host = SiteMatcher.host(page), !store.data.trustedSites.contains(host) else { return nil }
        return SiteMatcher.misplacedOwner(of: password, on: page, in: store.items)
    }

    /// La réponse ne dit jamais à la page si le compte est déjà connu.
    private func capture(_ request: BridgeRequest, _ browser: Browser) {
        guard let url = request.url, let origin = SiteMatcher.origin(url), let host = SiteMatcher.host(url), let password = request.password,
              !password.isEmpty, password.count <= 1000, !store.data.neverSave.contains(host) else { return }
        // Proposer d'enregistrer un faux site contredirait l'alerte.
        guard misplacedOwner(of: password, on: url) == nil else { return }
        let username = String((request.username ?? "").prefix(300)), known = SiteMatcher.items(for: url, in: store.items)
        if known.contains(where: { $0.password == password && (username.isEmpty || $0.username.caseInsensitiveCompare(username) == .orderedSame) }) { return }
        let changed = request.current.flatMap { current in known.first { !current.isEmpty && $0.password == current } }
        let existing = changed ?? (username.isEmpty ? (known.count == 1 ? known.first : nil) : known.first { $0.username.caseInsensitiveCompare(username) == .orderedSame })
        let shared = existing == nil ? SiteMatcher.duplicates(of: Item(username: username, password: password, urls: [origin]), in: store.items).first : nil
        proposeSave(Capture(origin: origin, username: username, password: password, existing: existing, shared: shared), browser)
    }

    private func summary(_ item: Item) -> BridgeResponse.Summary {
        .init(id: item.id, title: item.title, subtitle: item.subtitle, kind: item.kind.rawValue, environment: item.environment == .none ? "" : item.environment.title,
              hasPassword: !item.password.isEmpty, hasCode: !item.totp.isEmpty, url: item.urls.first)
    }
}

/// Messages précédés de leur taille sur 4 octets. Chrome utilise ce format, le socket local aussi.
public enum Frame {
    public static let limit = 1_000_000

    /// Chrome écrit la taille avec l'octet faible en premier. SSH fait l'inverse : `isSSH`.
    public static func read(_ descriptor: Int32, isSSH: Bool = false) -> Data? {
        guard let header = readExactly(descriptor, 4) else { return nil }
        let size = (isSSH ? Array(header) : header.reversed()).reduce(0) { $0 << 8 | Int($1) }
        guard size > 0, size <= limit else { return nil }
        return readExactly(descriptor, size)
    }

    private static func readExactly(_ descriptor: Int32, _ count: Int) -> Data? {
        var data = Data(count: count), done = 0
        while done < count {
            let n = data.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress! + done, count - done) }
            if n < 0, errno == EINTR { continue }
            guard n > 0 else { return nil }
            done += n
        }
        return data
    }

    @discardableResult
    public static func write(_ payload: Data, to descriptor: Int32, isSSH: Bool = false) -> Bool {
        let size = UInt32(payload.count)
        let data = withUnsafeBytes(of: isSSH ? size.bigEndian : size.littleEndian) { Data($0) } + payload
        var done = 0
        while done < data.count {
            let n = data.withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress! + done, data.count - done) }
            if n < 0, errno == EINTR { continue }
            guard n > 0 else { return false }
            done += n
        }
        return true
    }

    /// Appelle `body` avec l'adresse du socket. `nil` si le chemin dépasse la limite de macOS (103 octets).
    public static func withSocketAddress<T>(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }
}
