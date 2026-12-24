import Foundation

/// Un accès : tout ce qu'il faut pour entrer quelque part.
public struct Item: Codable, Identifiable, Hashable {
    public enum Kind: String, Codable, CaseIterable, Identifiable {
        case login, server, database, apiKey, note
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .login: "Site web"
            case .server: "Serveur"
            case .database: "Base de données"
            case .apiKey: "Clé d'API"
            case .note: "Note"
            }
        }
        public var plural: String {
            switch self {
            case .login: "Sites web"
            case .server: "Serveurs"
            case .database: "Bases de données"
            case .apiKey: "Clés d'API"
            case .note: "Notes"
            }
        }
        public var symbol: String {
            switch self {
            case .login: "globe"
            case .server: "server.rack"
            case .database: "cylinder.split.1x2"
            case .apiKey: "key.horizontal"
            case .note: "note.text"
            }
        }
        public var passwordLabel: String { self == .apiKey ? "Clé secrète" : "Mot de passe" }
        public var usernameLabel: String { self == .apiKey ? "Identifiant de la clé" : "Identifiant" }
    }

    public enum Environment: String, Codable, CaseIterable, Identifiable {
        case none, production, staging, development
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .none: "Aucun"
            case .production: "Production"
            case .staging: "Recette"
            case .development: "Développement"
            }
        }
    }

    public struct OldPassword: Codable, Hashable {
        public var password: String
        public var replacedAt: Date
    }

    public var id = UUID()
    public var kind = Kind.login
    public var title = ""
    public var username = ""
    public var password = ""
    /// Adresses où l'extension a le droit de remplir cet accès.
    public var urls: [String] = []
    public var host = ""
    public var port = ""
    public var database = ""
    public var engine = "postgresql"
    public var privateKey = ""
    /// Secret en base 32 ou adresse `otpauth://`.
    public var totp = ""
    public var notes = ""
    public var environment = Environment.none
    public var tags: [String] = []
    public var isFavorite = false
    /// Remplir dès l'ouverture du site, sans clic. Désactivé par défaut.
    public var autoFills = false
    public var expiresAt: Date?
    public var createdAt = Date()
    public var updatedAt = Date()
    public var passwordChangedAt = Date()
    public var lastUsedAt: Date?
    public var deletedAt: Date?
    public var history: [OldPassword] = []

    public init(kind: Kind = .login, title: String = "", username: String = "", password: String = "", urls: [String] = []) {
        self.kind = kind; self.title = title; self.username = username; self.password = password; self.urls = urls
    }

    /// Chaque champ absent prend sa valeur par défaut. Un ancien coffre s'ouvre donc après l'ajout d'un champ.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        kind = try c.decode(Kind.self, forKey: .kind)
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) throws -> T { try c.decodeIfPresent(T.self, forKey: key) ?? fallback }
        title = try value(.title, ""); username = try value(.username, ""); password = try value(.password, "")
        urls = try value(.urls, []); host = try value(.host, ""); port = try value(.port, "")
        database = try value(.database, ""); engine = try value(.engine, "postgresql"); privateKey = try value(.privateKey, "")
        totp = try value(.totp, ""); notes = try value(.notes, ""); environment = try value(.environment, .none)
        tags = try value(.tags, []); isFavorite = try value(.isFavorite, false)
        autoFills = try value(.autoFills, false)
        expiresAt = try c.decodeIfPresent(Date.self, forKey: .expiresAt)
        createdAt = try value(.createdAt, Date()); updatedAt = try value(.updatedAt, createdAt)
        passwordChangedAt = try value(.passwordChangedAt, createdAt)
        lastUsedAt = try c.decodeIfPresent(Date.self, forKey: .lastUsedAt)
        deletedAt = try c.decodeIfPresent(Date.self, forKey: .deletedAt)
        history = try value(.history, [])
    }

    /// Ce qui aide à reconnaître l'accès dans une liste.
    public var subtitle: String {
        switch kind {
        case .server, .database: return username.isEmpty ? host : "\(username)@\(host)"
        case .note: return "Note"
        default: return username.isEmpty ? (urls.first.flatMap(SiteMatcher.host) ?? kind.title) : username
        }
    }

    public func matches(_ query: String) -> Bool {
        let haystack = ([title, username, host, database, environment == .none ? "" : environment.title, kind.title] + urls + tags).joined(separator: " ")
        return query.split(separator: " ").allSatisfy { haystack.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    /// Commande ou adresse prête à coller dans un terminal. Elle ne contient jamais le mot de passe.
    public var connection: String? {
        guard !host.isEmpty else { return nil }
        let account = username.isEmpty ? "" : "\(username)@"
        switch kind {
        case .server: return "ssh " + (port.isEmpty || port == "22" ? "" : "-p \(port) ") + account + host
        case .database: return "\(engine)://\(account)\(host)" + (port.isEmpty ? "" : ":\(port)") + (database.isEmpty ? "" : "/\(database)")
        default: return nil
        }
    }

    public static let engines: [(id: String, title: String, port: String)] = [
        ("postgresql", "PostgreSQL", "5432"), ("mysql", "MySQL / MariaDB", "3306"), ("oracle", "Oracle", "1521"),
        ("sqlserver", "SQL Server", "1433"), ("mongodb", "MongoDB", "27017"), ("redis", "Redis", "6379"),
    ]
}

/// Une ligne du journal : qui a lu quel secret, et quand.
public struct LogEntry: Codable, Identifiable, Hashable {
    public enum Action: String, Codable {
        case copied, revealed, filled, signed, created, updated, deleted, browserApproved, browserRevoked
        public var title: String {
            switch self {
            case .copied: "Secret copié"
            case .revealed: "Mot de passe affiché"
            case .filled: "Rempli dans le navigateur"
            case .signed: "Clé SSH utilisée"
            case .created: "Accès créé"
            case .updated: "Accès modifié"
            case .deleted: "Accès supprimé"
            case .browserApproved: "Navigateur autorisé"
            case .browserRevoked: "Navigateur retiré"
            }
        }
    }
    public var id = UUID()
    public var date = Date()
    public var action: Action
    public var itemID: UUID?
    /// Copie du titre : la ligne reste lisible après la suppression de l'accès.
    public var title: String
    public var source: String
}

/// Un navigateur que l'utilisateur a autorisé à parler au coffre.
public struct Browser: Codable, Identifiable, Hashable {
    /// Équipe Apple et identifiant de l'app. Pour une app sans certificat : l'empreinte de son code.
    public var id: String
    public var name: String
    public var isSigned: Bool
    public init(id: String, name: String, isSigned: Bool) { self.id = id; self.name = name; self.isSigned = isSigned }
}

/// Filet de sécurité : si la page se ferme avant l'enregistrement, le mot de passe reste ici.
public struct GeneratedPassword: Codable, Identifiable, Hashable {
    public var id = UUID()
    public var date = Date()
    public var origin: String
    public var password: String
}

/// Tout ce que le coffre chiffre.
public struct VaultData: Codable, Equatable {
    public var items: [Item] = []
    public var log: [LogEntry] = []
    public var browsers: [Browser] = []
    /// Sites pour lesquels l'utilisateur a répondu « Jamais » à la proposition d'enregistrement.
    public var neverSave: [String] = []
    /// Mots de passe générés dans une page et pas encore enregistrés dans un accès.
    public var generated: [GeneratedPassword] = []
    /// Sites où l'utilisateur tape volontairement un mot de passe d'un autre site : plus d'alerte.
    public var trustedSites: [String] = []
    public init() {}

    /// Un coffre écrit par une ancienne version n'a pas tous les champs : chacun prend alors sa valeur par défaut.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = try c.decode([Item].self, forKey: .items)
        log = try c.decodeIfPresent([LogEntry].self, forKey: .log) ?? []
        browsers = try c.decodeIfPresent([Browser].self, forKey: .browsers) ?? []
        neverSave = try c.decodeIfPresent([String].self, forKey: .neverSave) ?? []
        generated = try c.decodeIfPresent([GeneratedPassword].self, forKey: .generated) ?? []
        trustedSites = try c.decodeIfPresent([String].self, forKey: .trustedSites) ?? []
    }
}
