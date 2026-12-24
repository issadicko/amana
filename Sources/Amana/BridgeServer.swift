import Foundation
import Security
import AmanaCore

/// Écoute l'extension sur un socket local. Chaque connexion porte une demande et une réponse.
///
/// Le serveur n'accepte que notre propre relais, reconnu à l'empreinte de son code. Il identifie ensuite le navigateur qui a lancé le relais.
final class BridgeServer {
    typealias Handler = @MainActor (BridgeRequest, Browser) -> BridgeResponse
    private let descriptor: Int32
    private let source: DispatchSourceRead
    private let queue = DispatchQueue(label: "bridge", attributes: .concurrent)

    init(handler: @escaping Handler) throws {
        signal(SIGPIPE, SIG_IGN)
        let path = Product.socketPath
        try FileManager.default.createDirectory(at: Product.dataFolder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw VaultError("Socket refusé (erreur \(errno)).") }
        unlink(path)
        guard Frame.withSocketAddress(path, { bind(descriptor, $0, $1) }) == 0, chmod(path, 0o600) == 0, listen(descriptor, 16) == 0 else {
            close(descriptor)
            throw VaultError("Socket indisponible (erreur \(errno)).")
        }
        self.descriptor = descriptor
        source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        source.setEventHandler { [queue] in
            let client = accept(descriptor, nil, nil)
            guard client >= 0 else { return }
            queue.async {
                defer { close(client) }
                var timeout = timeval(tv_sec: 5, tv_usec: 0)
                setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
                guard let browser = Peer.browser(for: client), let message = Frame.read(client),
                      let request = try? JSONDecoder().decode(BridgeRequest.self, from: message) else { return }
                let response = DispatchQueue.main.sync { MainActor.assumeIsolated { handler(request, browser) } }
                if let data = try? JSONEncoder().encode(response) { Frame.write(data, to: client) }
            }
        }
        source.resume()
    }

    func stop() {
        source.cancel()
        close(descriptor)
        unlink(Product.socketPath)
    }
}

/// Identifie le programme au bout du socket.
enum Peer {
    static func browser(for client: Int32) -> Browser? {
        var user: uid_t = 0, group: gid_t = 0
        guard getpeereid(client, &user, &group) == 0, user == getuid() else { return nil }

        // Le jeton d'audit désigne le processus sans ambiguïté, même si son numéro est réutilisé.
        var token = audit_token_t(), size = socklen_t(MemoryLayout<audit_token_t>.size)
        guard getsockopt(client, 0 /* SOL_LOCAL */, 0x006 /* LOCAL_PEERTOKEN */, &token, &size) == 0 else { return nil }
        let tokenData = withUnsafeBytes(of: token) { Data($0) }
        guard let host = code([kSecGuestAttributeAudit: tokenData]), let hash = fingerprint(host), hash == hostFingerprint else {
            NSLog("Connexion refusée : le programme n'est pas le relais de cette app.")
            return nil
        }

        var pid: pid_t = 0
        size = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(client, 0, 0x002 /* LOCAL_PEERPID */, &pid, &size) == 0 else { return nil }
        var info = proc_bsdinfo()
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0, info.pbi_ppid > 1 else { return nil }
        return describe(pid_t(info.pbi_ppid))
    }

    private static func describe(_ pid: pid_t) -> Browser? {
        guard let code = code([kSecGuestAttributePid: pid]), let info = information(code) else { return nil }
        let properties = info[kSecCodeInfoPList as String] as? [String: Any]
        let executable = (info[kSecCodeInfoMainExecutable as String] as? URL)?.lastPathComponent
        let name = properties?["CFBundleDisplayName"] as? String ?? properties?["CFBundleName"] as? String ?? executable ?? "Programme inconnu"
        var requirement: SecRequirement?
        SecRequirementCreateWithString("anchor apple generic" as CFString, [], &requirement)
        if let team = info[kSecCodeInfoTeamIdentifier as String] as? String, let identifier = info[kSecCodeInfoIdentifier as String] as? String,
           SecCodeCheckValidity(code, [], requirement) == errSecSuccess {
            return Browser(id: "\(team)/\(identifier)", name: name, isSigned: true)
        }
        // Sans certificat, seule l'empreinte du code identifie le programme. Elle change à chaque mise à jour.
        guard let hash = fingerprint(code) else { return nil }
        return Browser(id: "empreinte/" + hash.map { String(format: "%02x", $0) }.joined(), name: name, isSigned: false)
    }

    private static let hostFingerprint: Data? = {
        guard let url = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent(Product.hostExecutable) else { return nil }
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return nil }
        return information(code)?[kSecCodeInfoUnique as String] as? Data
    }()

    private static func code(_ attributes: [CFString: Any]) -> SecCode? {
        var code: SecCode?
        return SecCodeCopyGuestWithAttributes(nil, attributes as CFDictionary, [], &code) == errSecSuccess ? code : nil
    }

    private static func fingerprint(_ code: SecCode) -> Data? {
        guard SecCodeCheckValidity(code, [], nil) == errSecSuccess else { return nil }
        return information(code)?[kSecCodeInfoUnique as String] as? Data
    }

    private static func information(_ code: SecCode) -> [String: Any]? {
        var fixed: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &fixed) == errSecSuccess, let fixed else { return nil }
        return information(fixed)
    }

    private static func information(_ code: SecStaticCode) -> [String: Any]? {
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess else { return nil }
        return info as? [String: Any]
    }
}
