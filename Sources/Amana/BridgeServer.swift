import AppKit
import Security
import AmanaCore

/// Écoute l'extension sur un socket local. Chaque connexion porte une demande et une réponse.
///
/// Le serveur n'accepte que notre propre relais, reconnu à l'empreinte de son code. Il identifie ensuite le navigateur qui a lancé le relais.
final class BridgeServer {
    typealias Handler = @MainActor (BridgeRequest, Browser) -> BridgeResponse
    private let listener: LocalListener

    init(handler: @escaping Handler) throws {
        listener = try LocalListener(path: Product.socketPath) { client in
            var timeout = timeval(tv_sec: 5, tv_usec: 0)
            setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
            guard let browser = Peer.browser(for: client), let message = Frame.read(client),
                  let request = try? JSONDecoder().decode(BridgeRequest.self, from: message) else { return }
            let response = DispatchQueue.main.sync { MainActor.assumeIsolated { handler(request, browser) } }
            if let data = try? JSONEncoder().encode(response) { Frame.write(data, to: client) }
        }
    }

    func stop() { listener.stop() }
}

/// Identifie le programme au bout du socket.
enum Peer {
    static func browser(for client: Int32) -> Browser? {
        guard isSameUser(client) else { return nil }

        // Le jeton d'audit désigne le processus sans ambiguïté, même si son numéro est réutilisé.
        var token = audit_token_t(), size = socklen_t(MemoryLayout<audit_token_t>.size)
        guard getsockopt(client, 0 /* SOL_LOCAL */, 0x006 /* LOCAL_PEERTOKEN */, &token, &size) == 0 else { return nil }
        let tokenData = withUnsafeBytes(of: token) { Data($0) }
        guard let host = code([kSecGuestAttributeAudit: tokenData]), let hash = fingerprint(host), hash == hostFingerprint else {
            NSLog("Connexion refusée : le programme n'est pas le relais de cette app.")
            return nil
        }

        guard let pid = pid(of: client), let parent = parent(of: pid) else { return nil }
        return describe(parent)
    }

    private static func isSameUser(_ client: Int32) -> Bool {
        var user: uid_t = 0, group: gid_t = 0
        return getpeereid(client, &user, &group) == 0 && user == getuid()
    }

    private static func pid(of client: Int32) -> pid_t? {
        var pid: pid_t = 0, size = socklen_t(MemoryLayout<pid_t>.size)
        return getsockopt(client, 0, 0x002 /* LOCAL_PEERPID */, &pid, &size) == 0 ? pid : nil
    }

    private static func parent(of pid: pid_t) -> pid_t? {
        var info = proc_bsdinfo()
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0, info.pbi_ppid > 1 else { return nil }
        return pid_t(info.pbi_ppid)
    }

    /// Le programme qui utilise l'agent SSH : sa commande, et l'app d'où elle part (Terminal, un éditeur…).
    static func program(for client: Int32) -> SSHProgram? {
        guard isSameUser(client), let pid = pid(of: client) else { return nil }
        var app: Browser?, current: pid_t? = pid
        while let candidate = current, app == nil {
            // Un simple outil n'a pas d'identifiant de paquet : on remonte jusqu'à une vraie app.
            if NSRunningApplication(processIdentifier: candidate)?.bundleIdentifier != nil { app = describe(candidate) }
            current = parent(of: candidate)
        }
        return SSHProgram(command: command(of: pid), app: app)
    }

    /// Ligne de commande d'un processus : le nombre d'arguments, le chemin, des zéros, puis les arguments.
    private static func command(of pid: pid_t) -> String {
        var name = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
        guard sysctl(&name, 3, nil, &size, nil, 0) == 0, size > 4 else { return "" }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&name, 3, &buffer, &size, nil, 0) == 0, size > 4 else { return "" }
        let count = Int(buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
        let rest = buffer[4..<size].drop { $0 != 0 }.drop { $0 == 0 }
        let arguments = rest.split(separator: 0, maxSplits: count, omittingEmptySubsequences: false).prefix(count).map { String(decoding: $0, as: UTF8.self) }
        // Un argument peut contenir des retours à la ligne ou des caractères invisibles qui tromperaient l'œil.
        let text = arguments.joined(separator: " ").unicodeScalars.map { CharacterSet.controlCharacters.contains($0) ? " " : String($0) }.joined()
        return (arguments.first?.contains("/") == true ? text.replacingOccurrences(of: arguments[0], with: (arguments[0] as NSString).lastPathComponent, options: .anchored) : text)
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
