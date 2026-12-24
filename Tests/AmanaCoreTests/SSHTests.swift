import CryptoKit
import XCTest
@testable import AmanaCore

/// `ssh-keygen` sert de juge : il crée les clés, puis vérifie nos signatures.
final class SSHTests: XCTestCase {
    private var folder: URL!
    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }
    private func path(_ name: String) -> String { folder.appendingPathComponent(name).path }

    @discardableResult
    private func keygen(_ arguments: [String], input: Data = Data()) throws -> (status: Int32, output: String) {
        let process = Process(), output = Pipe(), entry = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-keygen")
        process.arguments = arguments
        process.standardOutput = output; process.standardError = output; process.standardInput = entry
        try process.run()
        entry.fileHandleForWriting.write(input); try entry.fileHandleForWriting.close()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return (process.terminationStatus, text)
    }

    /// Signe un contenu au format SSHSIG et le fait vérifier par `ssh-keygen -Y verify`.
    private func checkSignature(_ key: SSHKey, flags: UInt32, line: UInt = #line) throws {
        let message = Data("bonjour".utf8)
        var signed = Data("SSHSIG".utf8), armored = Data("SSHSIG".utf8)
        signed.appendSSH("essai"); signed.appendSSH(""); signed.appendSSH("sha256"); signed.appendSSH(Data(SHA256.hash(data: message)))
        XCTAssertEqual(SSHPurpose(signed, key: key.blob), .content(namespace: "essai"))
        armored.appendSSH(UInt32(1)); armored.appendSSH(key.blob); armored.appendSSH("essai"); armored.appendSSH(""); armored.appendSSH("sha256")
        armored.appendSSH(try key.sign(signed, flags: flags))
        try "-----BEGIN SSH SIGNATURE-----\n\(armored.base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed]))\n-----END SSH SIGNATURE-----\n"
            .write(toFile: path("sig"), atomically: true, encoding: .utf8)
        try "awa \(key.publicLine())\n".write(toFile: path("allowed"), atomically: true, encoding: .utf8)
        let result = try keygen(["-Y", "verify", "-f", path("allowed"), "-I", "awa", "-n", "essai", "-s", path("sig")], input: message)
        XCTAssertEqual(result.status, 0, result.output, line: line)
    }

    func testReadsAndSignsWithEveryKeyType() throws {
        let kinds: [(name: String, arguments: [String])] = [
            ("ed", ["-t", "ed25519"]), ("ec256", ["-t", "ecdsa", "-b", "256"]), ("ec384", ["-t", "ecdsa", "-b", "384"]), ("ec521", ["-t", "ecdsa", "-b", "521"]),
            ("rsa", ["-t", "rsa", "-b", "2048"]), ("rsa3072", ["-t", "rsa", "-b", "3072"]),
            ("rsa-pem", ["-t", "rsa", "-b", "2048", "-m", "PEM"]), ("rsa-pkcs8", ["-t", "rsa", "-b", "2048", "-m", "PKCS8"]),
            ("ec-pem", ["-t", "ecdsa", "-m", "PEM"]), ("ec-pkcs8", ["-t", "ecdsa", "-b", "384", "-m", "PKCS8"]),
        ]
        for kind in kinds {
            try keygen(kind.arguments + ["-q", "-N", "", "-C", "", "-f", path(kind.name)])
            let text = try String(contentsOfFile: path(kind.name), encoding: .utf8)
            let key = try SSHKey(text)
            let expected = try String(contentsOfFile: path(kind.name + ".pub"), encoding: .utf8).split(separator: " ").prefix(2).joined(separator: " ")
            XCTAssertEqual(key.publicLine(), expected.trimmingCharacters(in: .whitespacesAndNewlines), kind.name)
            XCTAssertTrue(try keygen(["-l", "-f", path(kind.name)]).output.contains(key.fingerprint), kind.name)
            // Collée dans un champ d'une seule ligne, la clé reste lisible.
            XCTAssertEqual(try SSHKey(text.replacingOccurrences(of: "\n", with: " ")).blob, key.blob, kind.name)
            // Plusieurs essais : la taille des nombres d'une signature ECDSA varie.
            for flags in key.type == "ssh-rsa" ? [2, 4] : [0, 0, 0, 0, 0] as [UInt32] { try checkSignature(key, flags: flags) }
        }
    }

    func testGeneratedKeyIsReadBySSHKeygen() throws {
        let text = SSHKey.generate(), key = try SSHKey(text)
        FileManager.default.createFile(atPath: path("new"), contents: Data(text.utf8), attributes: [.posixPermissions: 0o600])
        XCTAssertEqual(try keygen(["-y", "-f", path("new")]).output.trimmingCharacters(in: .whitespacesAndNewlines), key.publicLine())
        try checkSignature(key, flags: 0)
        XCTAssertNotEqual(try SSHKey(SSHKey.generate()).blob, key.blob)
    }

    func testRefusesWhatItCannotUse() throws {
        try keygen(["-t", "ed25519", "-q", "-N", "secret", "-f", path("locked")])
        try keygen(["-t", "rsa", "-b", "2048", "-m", "PEM", "-q", "-N", "secret", "-f", path("lockedpem")])
        for name in ["locked", "lockedpem"] {
            XCTAssertThrowsError(try SSHKey(String(contentsOfFile: path(name), encoding: .utf8))) { XCTAssertEqual($0 as? VaultError, SSHKey.encrypted) }
        }
        let valid = SSHKey.generate().split(separator: "\n")
        let cut = valid.prefix(2).joined(separator: "\n") + "\n-----END OPENSSH PRIVATE KEY-----"
        for text in ["", "bonjour", cut, "-----BEGIN OPENSSH PRIVATE KEY-----\n!!\n-----END OPENSSH PRIVATE KEY-----"] {
            XCTAssertThrowsError(try SSHKey(text)) { XCTAssertEqual($0 as? VaultError, SSHKey.unreadable) }
        }
        try keygen(["-t", "rsa", "-b", "2048", "-q", "-N", "", "-f", path("rsa")])
        XCTAssertThrowsError(try SSHKey(String(contentsOfFile: path("rsa"), encoding: .utf8)).sign(Data([1]), flags: 0))
    }

    func testReadsAgentRequests() {
        XCTAssertEqual(SSHAgentRequest(Data([11])), .list)
        XCTAssertEqual(SSHAgentRequest(Data()), .unsupported)
        XCTAssertEqual(SSHAgentRequest(Data([13, 0, 0, 0, 200, 1])), .unsupported)
        // 17 et 25 : ajouter une clé à l'agent. Amana refuse.
        XCTAssertEqual(SSHAgentRequest(Data([17])), .unsupported)
        var sign = Data([13]); sign.appendSSH("clé"); sign.appendSSH("texte"); sign.appendSSH(UInt32(4))
        XCTAssertEqual(SSHAgentRequest(sign), .sign(key: Data("clé".utf8), data: Data("texte".utf8), flags: 4))
        for flag in [0, 1] as [UInt8] {
            var bind = Data([27]); bind.appendSSH("session-bind@openssh.com"); bind.appendSSH("hôte"); bind.appendSSH("session"); bind.appendSSH("signature"); bind.append(flag)
            XCTAssertEqual(SSHAgentRequest(bind), .bind(isForwarded: flag == 1))
        }
    }

    func testOnlySignsLoginsAndContents() {
        func login(method: String = "publickey", key: String = "clé") -> Data {
            var data = Data(); data.appendSSH("session"); data.append(50); data.appendSSH("deploy"); data.appendSSH("ssh-connection")
            data.appendSSH(method); data.append(1); data.appendSSH("ssh-ed25519"); data.appendSSH(key)
            return data
        }
        let key = Data("clé".utf8)
        XCTAssertEqual(SSHPurpose(login(), key: key), .login(user: "deploy"))
        XCTAssertEqual(SSHPurpose(login(method: "publickey-hostbound-v00@openssh.com"), key: key), .login(user: "deploy"))
        XCTAssertNil(SSHPurpose(login(method: "password"), key: key))
        XCTAssertNil(SSHPurpose(login(key: "autre"), key: key))
        XCTAssertNil(SSHPurpose(Data("n'importe quoi".utf8), key: key))
        XCTAssertNil(SSHPurpose(Data(), key: key))
    }

    func testKeyringOrder() {
        func server(_ title: String, _ host: String, _ key: String = SSHKey.generate()) -> Item { var item = Item(kind: .server, title: title); item.host = host; item.privateKey = key; return item }
        let shared = SSHKey.generate()
        var trashed = server("Ancien", "vieux.fr"); trashed.deletedAt = Date()
        let items = [server("Zoé", "github.com", shared), server("Boutique", "10.0.0.1"), server("Copie", "autre.fr", shared), server("Illisible", "x.fr", "abc"), trashed]
        func titles(_ command: String) -> [String] { SSHKeyring.entries(in: items, command: command).map(\.item.title) }
        XCTAssertEqual(titles("ssh prod"), ["Boutique", "Copie"])
        XCTAssertEqual(titles("ssh git@github.com git-receive-pack 'a/b.git'"), ["Zoé", "Boutique"])
        XCTAssertEqual(titles("ssh -p 22 root@10.0.0.1"), ["Boutique", "Copie"])
        XCTAssertEqual(titles("ssh root@110.0.0.1"), ["Boutique", "Copie"])
    }

    func testConfigBlock() throws {
        let file = folder.appendingPathComponent("ssh/config"), config = SSHConfig(url: file, socket: "/tmp/avec espace/agent.sock")
        XCTAssertFalse(config.isLinked)
        try config.link()
        XCTAssertTrue(config.isLinked)
        XCTAssertFalse(config.hasOtherAgent)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int, 0o600)
        try config.unlink()
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "")

        for original in ["Host prod\n  User deploy\n", "Host prod\n  User deploy"] {
            try Data(original.utf8).write(to: file)
            try config.link(); try config.link()
            XCTAssertEqual(try String(contentsOf: file, encoding: .utf8).components(separatedBy: "IdentityAgent").count, 2)
            try config.unlink()
            XCTAssertEqual(try String(contentsOf: file, encoding: .utf8).trimmingCharacters(in: .newlines), original.trimmingCharacters(in: .newlines))
        }
        try Data("Host *\n  IdentityAgent ~/autre.sock\n".utf8).write(to: file)
        XCTAssertTrue(config.hasOtherAgent)

        // Un lien vers un autre dossier reste un lien.
        let link = folder.appendingPathComponent("lien")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        try SSHConfig(url: link, socket: "/tmp/a").link()
        XCTAssertNotNil(try? FileManager.default.destinationOfSymbolicLink(atPath: link.path))
        XCTAssertTrue(config.isLinked)
    }
}
