import CryptoKit
import Foundation
import Security

/// Lit le format binaire de SSH : des entiers de 32 bits et des chaînes précédées de leur taille.
struct SSHReader {
    private var rest: Data
    init(_ data: Data) { rest = Data(data) }

    mutating func bytes(_ count: Int) throws -> Data {
        guard count >= 0, count <= rest.count else { throw SSHKey.unreadable }
        defer { rest = Data(rest.dropFirst(count)) }
        return Data(rest.prefix(count))
    }
    mutating func byte() throws -> UInt8 { try bytes(1)[0] }
    mutating func number() throws -> UInt32 { try bytes(4).reduce(0) { $0 << 8 | UInt32($1) } }
    mutating func string() throws -> Data { try bytes(Int(number())) }
    mutating func text() throws -> String { String(decoding: try string(), as: UTF8.self) }
}

extension Data {
    mutating func appendSSH(_ number: UInt32) { Swift.withUnsafeBytes(of: number.bigEndian) { append(contentsOf: $0) } }
    mutating func appendSSH(_ string: Data) { appendSSH(UInt32(string.count)); append(string) }
    mutating func appendSSH(_ text: String) { appendSSH(Data(text.utf8)) }
    /// Entier positif de taille libre : sans zéros inutiles, avec un zéro devant si le premier bit vaut 1.
    var positiveInteger: Data {
        let trimmed = Data(drop { $0 == 0 })
        return (trimmed.first ?? 0) & 0x80 != 0 ? [0] + trimmed : trimmed
    }
}

/// Une clé privée SSH : lit son fichier, calcule sa partie publique et signe.
public struct SSHKey {
    private enum Secret {
        case ed25519(Curve25519.Signing.PrivateKey)
        case p256(P256.Signing.PrivateKey), p384(P384.Signing.PrivateKey), p521(P521.Signing.PrivateKey)
        case rsa(SecKey)
    }
    private let secret: Secret
    /// La clé publique, telle que les serveurs la connaissent.
    public let blob: Data
    public let type: String

    public static let unreadable = VaultError("Ce texte n'est pas une clé privée SSH lisible.")
    public static let encrypted = VaultError("Cette clé est protégée par une phrase secrète. Amana ne sait pas encore l'ouvrir.")
    public static let unsupported = VaultError("Amana ne gère pas ce type de clé. Utilise Ed25519, ECDSA ou RSA.")

    /// Accepte les fichiers de `ssh-keygen` : format OpenSSH, ou PEM pour RSA et ECDSA.
    public init(_ text: String) throws {
        // Un champ de texte peut remplacer les retours à la ligne par des espaces : on ne garde que la base 64.
        guard let start = text.range(of: #"-----BEGIN [A-Z ]*PRIVATE KEY-----"#, options: .regularExpression),
              let end = text.range(of: "-----END ", range: start.upperBound..<text.endIndex) else { throw Self.unreadable }
        let label = text[start].dropFirst(11).dropLast(5), body = text[start.upperBound..<end.lowerBound]
        guard !body.contains("Proc-Type"), label != "ENCRYPTED PRIVATE KEY" else { throw Self.encrypted }
        guard let data = Data(base64Encoded: body.filter { !$0.isWhitespace }) else { throw Self.unreadable }
        switch label {
        case "OPENSSH PRIVATE KEY": secret = try Self.openSSH(data)
        case "RSA PRIVATE KEY": secret = .rsa(try Self.rsa(pkcs1: data))
        case "EC PRIVATE KEY", "PRIVATE KEY": secret = try Self.pem(String(label), data)
        default: throw Self.unsupported
        }
        (type, blob) = try Self.publicPart(secret)
    }

    // MARK: Lecture

    private static func openSSH(_ data: Data) throws -> Secret {
        let magic = Data("openssh-key-v1\0".utf8)
        guard data.starts(with: magic) else { throw unreadable }
        var file = SSHReader(data.dropFirst(magic.count))
        guard try file.text() == "none" else { throw encrypted }
        _ = try file.string(); _ = try file.string()
        guard try file.number() == 1 else { throw unreadable }
        _ = try file.string()
        var key = SSHReader(try file.string())
        guard try key.number() == key.number() else { throw unreadable }
        let type = try key.text()
        do {
            switch type {
            case "ssh-ed25519":
                _ = try key.string()
                return .ed25519(try .init(rawRepresentation: try key.string().prefix(32)))
            case "ecdsa-sha2-nistp256", "ecdsa-sha2-nistp384", "ecdsa-sha2-nistp521":
                _ = try key.string(); _ = try key.string()
                let scalar = Data(try key.string().drop { $0 == 0 })
                func padded(_ size: Int) -> Data { Data(count: max(0, size - scalar.count)) + scalar }
                if type.hasSuffix("256") { return .p256(try .init(rawRepresentation: padded(32))) }
                if type.hasSuffix("384") { return .p384(try .init(rawRepresentation: padded(48))) }
                return .p521(try .init(rawRepresentation: padded(66)))
            case "ssh-rsa":
                let n = try key.string(), e = try key.string(), d = try key.string(), inverse = try key.string(), p = try key.string(), q = try key.string()
                // OpenSSH ne garde pas ces deux restes, mais macOS les exige.
                let numbers = [Data([0]), n, e, d, p, q, remainder(d, minusOne(p)), remainder(d, minusOne(q)), inverse]
                return .rsa(try rsa(pkcs1: DER.sequence(numbers.map(DER.integer))))
            default: throw unsupported
            }
        } catch let error as VaultError { throw error } catch { throw unreadable }
    }

    private static func pem(_ label: String, _ data: Data) throws -> Secret {
        guard var parts = DER.read(data).first.map({ DER.read($0.content) }) else { throw unreadable }
        if label == "PRIVATE KEY" {
            // PKCS#8 : version, algorithme, puis la clé elle-même dans une chaîne d'octets.
            guard parts.count >= 3, parts[2].tag == 0x04 else { throw unsupported }
            let content = parts[2].content
            parts = DER.read(content).first.map { DER.read($0.content) } ?? []
            if parts.count >= 9 { return .rsa(try rsa(pkcs1: content)) }
        }
        // ECDSA : version, nombre secret, puis la courbe et la clé publique. `ssh-keygen` de macOS décrit la courbe en entier,
        // ce que CryptoKit refuse. La taille du nombre désigne la courbe, et la clé publique confirme que c'est la bonne.
        guard parts.count >= 2, parts[1].tag == 0x04, let point = parts.first(where: { $0.tag == 0xa1 }).flatMap({ DER.read($0.content).first })?.content.dropFirst() else { throw unsupported }
        let scalar = parts[1].content
        if let key = try? P256.Signing.PrivateKey(rawRepresentation: scalar), key.publicKey.x963Representation == point { return .p256(key) }
        if let key = try? P384.Signing.PrivateKey(rawRepresentation: scalar), key.publicKey.x963Representation == point { return .p384(key) }
        if let key = try? P521.Signing.PrivateKey(rawRepresentation: scalar), key.publicKey.x963Representation == point { return .p521(key) }
        throw unsupported
    }

    private static func rsa(pkcs1: Data) throws -> SecKey {
        let attributes = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPrivate] as CFDictionary
        guard let key = SecKeyCreateWithData(pkcs1 as CFData, attributes, nil) else { throw unsupported }
        return key
    }

    private static func minusOne(_ number: Data) -> Data {
        var bytes = Array(number), index = bytes.count - 1
        while index >= 0 { if bytes[index] > 0 { bytes[index] -= 1; break }; bytes[index] = 255; index -= 1 }
        return Data(bytes)
    }

    /// Reste de la division, bit par bit. Lent, mais il ne sert qu'à la lecture d'une clé RSA.
    static func remainder(_ number: Data, _ divisor: Data) -> Data {
        let divisor = [0] + Array(divisor.drop { $0 == 0 })
        guard divisor.count > 1 else { return Data([0]) }
        var rest = [UInt8](repeating: 0, count: divisor.count)
        for byte in number {
            for shift in (0..<8).reversed() {
                var carry = byte >> UInt8(shift) & 1
                for i in rest.indices.reversed() { let high = rest[i] >> 7; rest[i] = rest[i] << 1 | carry; carry = high }
                guard !rest.lexicographicallyPrecedes(divisor) else { continue }
                var borrow = 0
                for i in rest.indices.reversed() {
                    let difference = Int(rest[i]) - Int(divisor[i]) - borrow
                    borrow = difference < 0 ? 1 : 0
                    rest[i] = UInt8(truncatingIfNeeded: difference)
                }
            }
        }
        return Data(rest)
    }

    // MARK: Partie publique

    private static func publicPart(_ secret: Secret) throws -> (String, Data) {
        func pack(_ type: String, _ parts: [Data]) -> (String, Data) {
            var blob = Data()
            blob.appendSSH(type)
            parts.forEach { blob.appendSSH($0) }
            return (type, blob)
        }
        func ecdsa(_ curve: String, _ point: Data) -> (String, Data) { pack("ecdsa-sha2-" + curve, [Data(curve.utf8), point]) }
        switch secret {
        case .ed25519(let key): return pack("ssh-ed25519", [key.publicKey.rawRepresentation])
        case .p256(let key): return ecdsa("nistp256", key.publicKey.x963Representation)
        case .p384(let key): return ecdsa("nistp384", key.publicKey.x963Representation)
        case .p521(let key): return ecdsa("nistp521", key.publicKey.x963Representation)
        case .rsa(let key):
            guard let publicKey = SecKeyCopyPublicKey(key), let data = SecKeyCopyExternalRepresentation(publicKey, nil) as Data?,
                  let numbers = DER.read(data).first.map({ DER.read($0.content) }), numbers.count == 2 else { throw unreadable }
            return pack("ssh-rsa", [numbers[1].content.positiveInteger, numbers[0].content.positiveInteger])
        }
    }

    /// La ligne à coller dans GitHub ou dans `authorized_keys`.
    public func publicLine(comment: String = "") -> String {
        let comment = comment.split(whereSeparator: \.isWhitespace).joined(separator: "-")
        return "\(type) \(blob.base64EncodedString())" + (comment.isEmpty ? "" : " \(comment)")
    }
    /// L'empreinte, écrite comme le fait `ssh-keygen -l`.
    public var fingerprint: String { "SHA256:" + Data(SHA256.hash(data: blob)).base64EncodedString().replacingOccurrences(of: "=", with: "") }

    // MARK: Signature

    /// `flags` : 2 pour RSA avec SHA-256, 4 pour RSA avec SHA-512. Les autres types l'ignorent.
    public func sign(_ data: Data, flags: UInt32) throws -> Data {
        func ecdsa(_ raw: Data) -> Data {
            var pair = Data()
            pair.appendSSH(raw.prefix(raw.count / 2).positiveInteger)
            pair.appendSSH(raw.suffix(raw.count / 2).positiveInteger)
            return pair
        }
        var name = type
        let signature: Data
        switch secret {
        case .ed25519(let key): signature = try key.signature(for: data)
        case .p256(let key): signature = ecdsa(try key.signature(for: data).rawRepresentation)
        case .p384(let key): signature = ecdsa(try key.signature(for: data).rawRepresentation)
        case .p521(let key): signature = ecdsa(try key.signature(for: data).rawRepresentation)
        case .rsa(let key):
            // Sans indication, le protocole demande SHA-1. Ce calcul n'est plus sûr : Amana refuse.
            guard flags & 6 != 0 else { throw VaultError("Ce serveur demande une signature SHA-1, qui n'est plus sûre.") }
            let isLong = flags & 4 != 0
            name = isLong ? "rsa-sha2-512" : "rsa-sha2-256"
            guard let made = SecKeyCreateSignature(key, isLong ? .rsaSignatureMessagePKCS1v15SHA512 : .rsaSignatureMessagePKCS1v15SHA256, data as CFData, nil) else {
                throw VaultError("La signature a échoué.")
            }
            signature = made as Data
        }
        var result = Data()
        result.appendSSH(name)
        result.appendSSH(signature)
        return result
    }

    // MARK: Création

    /// Crée une clé Ed25519, au format de `ssh-keygen`.
    public static func generate() -> String {
        let key = Curve25519.Signing.PrivateKey(), publicKey = key.publicKey.rawRepresentation, check = UInt32.random(in: .min ... .max)
        var blob = Data(), secret = Data(), file = Data("openssh-key-v1\0".utf8)
        blob.appendSSH("ssh-ed25519"); blob.appendSSH(publicKey)
        secret.appendSSH(check); secret.appendSSH(check)
        secret.append(blob)
        secret.appendSSH(key.rawRepresentation + publicKey)
        secret.appendSSH("")
        var padding: UInt8 = 1
        while secret.count % 8 != 0 { secret.append(padding); padding += 1 }
        file.appendSSH("none"); file.appendSSH("none"); file.appendSSH(""); file.appendSSH(UInt32(1))
        file.appendSSH(blob); file.appendSSH(secret)
        return "-----BEGIN OPENSSH PRIVATE KEY-----\n\(file.base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed]))\n-----END OPENSSH PRIVATE KEY-----\n"
    }
}

/// Le strict nécessaire du format DER, utilisé par les clés RSA.
private enum DER {
    static func wrap(_ tag: UInt8, _ content: Data) -> Data {
        guard content.count > 127 else { return [tag, UInt8(content.count)] + content }
        let size = withUnsafeBytes(of: UInt32(content.count).bigEndian) { Data($0) }.drop { $0 == 0 }
        return [tag, 0x80 | UInt8(size.count)] + size + content
    }
    static func integer(_ number: Data) -> Data { let value = number.positiveInteger; return wrap(0x02, value.isEmpty ? Data([0]) : value) }
    static func sequence(_ parts: [Data]) -> Data { wrap(0x30, parts.reduce(Data(), +)) }

    /// Éléments posés à la suite. S'arrête au premier élément mal formé.
    static func read(_ data: Data) -> [(tag: UInt8, content: Data)] {
        let bytes = Array(data)
        var index = 0, found: [(UInt8, Data)] = []
        while index + 2 <= bytes.count {
            let tag = bytes[index]
            var size = Int(bytes[index + 1])
            index += 2
            if size > 127 {
                let count = size & 0x7f
                guard count <= 4, index + count <= bytes.count else { break }
                size = bytes[index..<index + count].reduce(0) { $0 << 8 | Int($1) }
                index += count
            }
            guard size <= bytes.count - index else { break }
            found.append((tag, Data(bytes[index..<index + size])))
            index += size
        }
        return found
    }
}
