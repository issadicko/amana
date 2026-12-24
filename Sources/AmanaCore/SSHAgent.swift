import Foundation

/// Une demande reçue par l'agent (protocole d'OpenSSH, fichier PROTOCOL.agent).
public enum SSHAgentRequest: Equatable {
    case list
    case sign(key: Data, data: Data, flags: UInt32)
    /// `ssh` précise à quelle connexion il parle, et si la demande vient d'un serveur distant (`ssh -A`).
    case bind(isForwarded: Bool)
    case unsupported

    public init(_ message: Data) {
        var reader = SSHReader(message)
        self = .unsupported
        guard let type = try? reader.byte() else { return }
        switch type {
        case 11: self = .list
        case 13:
            guard let key = try? reader.string(), let data = try? reader.string(), let flags = try? reader.number() else { return }
            self = .sign(key: key, data: data, flags: flags)
        case 27:
            guard (try? reader.text()) == "session-bind@openssh.com", (try? reader.string()) != nil, (try? reader.string()) != nil,
                  (try? reader.string()) != nil, let flag = try? reader.byte() else { return }
            self = .bind(isForwarded: flag != 0)
        default: return
        }
    }

    public static let failure = Data([5]), success = Data([6])

    public static func identities(_ keys: [(blob: Data, comment: String)]) -> Data {
        var message = Data([12])
        message.appendSSH(UInt32(keys.count))
        for key in keys { message.appendSSH(key.blob); message.appendSSH(key.comment) }
        return message
    }

    public static func signature(_ signature: Data) -> Data {
        var message = Data([14])
        message.appendSSH(signature)
        return message
    }
}

/// À quoi servira la signature. L'agent ne signe que ces deux formes : un programme ne peut pas lui faire signer n'importe quoi.
public enum SSHPurpose: Equatable {
    case login(user: String)
    /// Signature d'un contenu : « git » pour un commit.
    case content(namespace: String)

    public init?(_ data: Data, key: Data) {
        if data.starts(with: Data("SSHSIG".utf8)) {
            var reader = SSHReader(data.dropFirst(6))
            guard let namespace = try? reader.text(), !namespace.isEmpty else { return nil }
            self = .content(namespace: namespace)
            return
        }
        var reader = SSHReader(data)
        guard let session = try? reader.string(), !session.isEmpty, (try? reader.byte()) == 50, let user = try? reader.text(),
              (try? reader.text()) == "ssh-connection", let method = try? reader.text(),
              ["publickey", "publickey-hostbound-v00@openssh.com"].contains(method),
              (try? reader.byte()) == 1, (try? reader.string()) != nil, (try? reader.string()) == key else { return nil }
        self = .login(user: user)
    }
}

/// Les clés du coffre, dans l'ordre où l'agent les propose.
public enum SSHKeyring {
    public struct Entry {
        public let item: Item
        public let key: SSHKey
    }

    /// Un serveur coupe souvent la connexion après 6 clés refusées. Les accès dont l'hôte figure dans la commande passent donc en premier.
    public static func entries(in items: [Item], command: String) -> [Entry] {
        let words = Set(command.lowercased().split { $0.isWhitespace || "@/[]".contains($0) }.flatMap { word -> [String] in
            [String(word), word.split(separator: ":").first.map(String.init) ?? ""]
        })
        let isCalled = { (item: Item) in !item.host.isEmpty && words.contains(item.host.lowercased()) }
        var seen = Set<Data>()
        return items.filter { $0.deletedAt == nil && !$0.privateKey.isEmpty }
            .sorted { isCalled($0) != isCalled($1) ? isCalled($0) : $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            .compactMap { item in (try? SSHKey(item.privateKey)).map { Entry(item: item, key: $0) } }
            .filter { seen.insert($0.key.blob).inserted }
    }
}

/// Le bloc qu'Amana ajoute à `~/.ssh/config` pour que `ssh` et `git` utilisent l'agent.
public struct SSHConfig {
    private static let start = "# Amana : début", end = "# Amana : fin"
    public let url: URL
    public let socket: String

    public init(url: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh/config"), socket: String = Product.agentSocketPath) {
        // Certains gardent ce fichier ailleurs, derrière un lien : on modifie le vrai fichier et le lien reste en place.
        self.url = url.resolvingSymlinksInPath()
        self.socket = socket
    }

    public var lines: String { "Host *\n  IdentityAgent \"\((socket as NSString).abbreviatingWithTildeInPath)\"" }

    private func read() throws -> String {
        guard FileManager.default.fileExists(atPath: url.path) else { return "" }
        return try String(contentsOf: url, encoding: .utf8)
    }
    private static func withoutBlock(_ text: String) -> String {
        guard let first = text.range(of: start), let last = text.range(of: end, range: first.upperBound..<text.endIndex) else { return text }
        var rest = text
        let tail = text[last.upperBound...].first == "\n" ? text.index(after: last.upperBound) : last.upperBound
        let head = text[..<first.lowerBound].hasSuffix("\n\n") ? text.index(before: first.lowerBound) : first.lowerBound
        rest.removeSubrange(head..<tail)
        return rest
    }

    public var isLinked: Bool { (try? read())?.contains(Self.start) == true }
    /// `ssh` garde la première valeur lue : un autre agent déclaré plus haut passe avant Amana.
    public var hasOtherAgent: Bool {
        guard let text = try? read() else { return false }
        return Self.withoutBlock(text).split(separator: "\n").contains { $0.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("identityagent") }
    }

    public func link() throws {
        var text = Self.withoutBlock(try read())
        if !text.isEmpty { text += text.hasSuffix("\n") ? "\n" : "\n\n" }
        try write(text + "\(Self.start)\n\(lines)\n\(Self.end)\n")
    }
    public func unlink() throws { if isLinked { try write(Self.withoutBlock(try read())) } }

    private func write(_ text: String) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let mode = (try? manager.attributesOfItem(atPath: url.path))?[.posixPermissions] ?? 0o600
        try Data(text.utf8).write(to: url, options: .atomic)
        try manager.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
    }
}
