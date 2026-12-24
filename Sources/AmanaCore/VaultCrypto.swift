import CommonCrypto
import CryptoKit
import Foundation
import LocalAuthentication
import Security

/// Le fichier du coffre, tel qu'il est écrit sur le disque.
///
/// Une clé aléatoire de 256 bits, la « clé du coffre », chiffre les données. Le mot de passe maître, le code de secours
/// et Touch ID ouvrent chacun leur propre copie chiffrée de cette clé. Changer un moyen d'accès ne touche donc pas aux autres.
public struct VaultFile: Codable, Equatable {
    public struct KDF: Codable, Equatable {
        var algorithm = "PBKDF2-HMAC-SHA512"
        var iterations: Int
        var salt: Data
    }
    public struct TouchID: Codable, Equatable {
        /// Clé privée chiffrée par la Secure Enclave. Seule la puce de ce Mac sait s'en servir.
        var enclaveKey: Data
        var ephemeralPublicKey: Data
        var sealedKey: Data
    }

    public var format = 1
    public var id: UUID
    var kdf: KDF
    var passwordKey: Data
    var recoveryKey: Data
    public internal(set) var touchID: TouchID?
    var payload: Data
}

public enum VaultCrypto {
    /// Environ 0,3 s sur une puce M1. L'OWASP demande au moins 210 000 itérations avec SHA-512.
    public static let defaultIterations = 600_000

    // MARK: Primitives

    public static func randomData(_ count: Int) -> Data {
        var data = Data(count: count)
        let status = data.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, count, $0.baseAddress!) }
        // Un coffre créé sans vrai hasard serait pire que pas de coffre.
        precondition(status == errSecSuccess, "Le générateur aléatoire du système ne répond pas")
        return data
    }

    static func passwordKey(_ password: String, _ kdf: VaultFile.KDF) throws -> SymmetricKey {
        guard kdf.algorithm == "PBKDF2-HMAC-SHA512", (1_000...20_000_000).contains(kdf.iterations), kdf.salt.count >= 16 else { throw VaultError.damaged }
        // « é » peut s'écrire de deux façons en Unicode. NFKC donne toujours les mêmes octets.
        let bytes = Array(password.precomposedStringWithCompatibilityMapping.utf8)
        var output = [UInt8](repeating: 0, count: 32)
        defer { memset_s(&output, output.count, 0, output.count) }
        let status = kdf.salt.withUnsafeBytes { salt in
            bytes.withUnsafeBufferPointer { pointer in
                pointer.withMemoryRebound(to: CChar.self) {
                    CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), $0.baseAddress, bytes.count, salt.bindMemory(to: UInt8.self).baseAddress, salt.count,
                                         CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA512), UInt32(kdf.iterations), &output, output.count)
                }
            }
        }
        guard status == kCCSuccess else { throw VaultError("La dérivation de la clé a échoué (code \(status)).") }
        return SymmetricKey(data: output)
    }

    /// `purpose` lie chaque bloc chiffré à son rôle et à son coffre : un bloc déplacé ailleurs ne s'ouvre plus.
    private static func context(_ purpose: String, _ id: UUID) -> Data { Data("amana/1/\(purpose)/\(id.uuidString)".utf8) }

    static func seal(_ data: Data, _ key: SymmetricKey, _ purpose: String, _ id: UUID) throws -> Data {
        try AES.GCM.seal(data, using: key, authenticating: context(purpose, id)).combined!
    }

    static func open(_ data: Data, _ key: SymmetricKey, _ purpose: String, _ id: UUID) throws -> Data {
        try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key, authenticating: context(purpose, id))
    }

    // MARK: Code de secours

    /// 160 bits en base 32, par groupes de quatre. Trop long pour être deviné : pas besoin de dérivation lente.
    public static func makeRecoveryCode() -> String {
        let text = Base32.encode(randomData(20))
        return stride(from: 0, to: text.count, by: 4).map { String(text.dropFirst($0).prefix(4)) }.joined(separator: "-")
    }

    private static func recoveryKey(_ code: String, _ id: UUID) throws -> SymmetricKey {
        guard let secret = Base32.decode(code), secret.count == 20 else { throw VaultError.wrongRecovery }
        return HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: secret), info: context("recovery-kdf", id), outputByteCount: 32)
    }

    // MARK: Coffre

    public static func create(password: String, recoveryCode: String, payload: Data, iterations: Int = defaultIterations) throws -> (VaultFile, SymmetricKey) {
        let id = UUID(), key = SymmetricKey(size: .bits256)
        let kdf = VaultFile.KDF(iterations: iterations, salt: randomData(16))
        let raw = key.withUnsafeBytes { Data($0) }
        let file = VaultFile(id: id, kdf: kdf,
                             passwordKey: try seal(raw, passwordKey(password, kdf), "password", id),
                             recoveryKey: try seal(raw, recoveryKey(recoveryCode, id), "recovery", id),
                             payload: try seal(payload, key, "payload", id))
        return (file, key)
    }

    public static func key(of file: VaultFile, password: String) throws -> SymmetricKey {
        let derived = try passwordKey(password, file.kdf)
        guard let raw = try? open(file.passwordKey, derived, "password", file.id) else { throw VaultError.wrongPassword }
        return SymmetricKey(data: raw)
    }

    public static func key(of file: VaultFile, recoveryCode: String) throws -> SymmetricKey {
        guard let raw = try? open(file.recoveryKey, recoveryKey(recoveryCode, file.id), "recovery", file.id) else { throw VaultError.wrongRecovery }
        return SymmetricKey(data: raw)
    }

    public static func payload(of file: VaultFile, key: SymmetricKey) throws -> Data {
        guard let data = try? open(file.payload, key, "payload", file.id) else { throw VaultError.damaged }
        return data
    }

    // MARK: Touch ID

    public static var hasTouchID: Bool {
        SecureEnclave.isAvailable && LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    }

    private static func touchKey(_ secret: SharedSecret, _ id: UUID) -> SymmetricKey {
        secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: Data(), sharedInfo: context("touchid-kdf", id), outputByteCount: 32)
    }

    /// Crée une clé dans la Secure Enclave. La puce exige une empreinte pour chaque usage.
    /// `biometryCurrentSet` détruit cet accès dès que quelqu'un ajoute une empreinte au Mac.
    static func enrollTouchID(_ key: SymmetricKey, _ id: UUID) throws -> VaultFile.TouchID {
        var error: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, [.privateKeyUsage, .biometryCurrentSet], &error) else {
            throw VaultError("macOS refuse de créer la clé Touch ID.")
        }
        return try wrap(key, id, SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: access))
    }

    /// Chiffrer pour Touch ID n'utilise que la clé publique, donc sans demander l'empreinte.
    private static func wrap(_ key: SymmetricKey, _ id: UUID, _ enclave: SecureEnclave.P256.KeyAgreement.PrivateKey) throws -> VaultFile.TouchID {
        let ephemeral = P256.KeyAgreement.PrivateKey()
        let secret = try ephemeral.sharedSecretFromKeyAgreement(with: enclave.publicKey)
        return VaultFile.TouchID(enclaveKey: enclave.dataRepresentation, ephemeralPublicKey: ephemeral.publicKey.x963Representation,
                                 sealedKey: try seal(key.withUnsafeBytes { Data($0) }, touchKey(secret, id), "touchid", id))
    }

    static func rewrap(_ touchID: VaultFile.TouchID, _ key: SymmetricKey, _ id: UUID) throws -> VaultFile.TouchID {
        try wrap(key, id, SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: touchID.enclaveKey))
    }

    /// Affiche la demande d'empreinte et attend la réponse. À appeler hors du fil principal.
    static func keyWithTouchID(of file: VaultFile, context authentication: LAContext) throws -> SymmetricKey {
        guard let touchID = file.touchID else { throw VaultError("Touch ID n'est pas activé pour ce coffre.") }
        let enclave = try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: touchID.enclaveKey, authenticationContext: authentication)
        let secret = try enclave.sharedSecretFromKeyAgreement(with: P256.KeyAgreement.PublicKey(x963Representation: touchID.ephemeralPublicKey))
        return SymmetricKey(data: try open(touchID.sealedKey, touchKey(secret, file.id), "touchid", file.id))
    }
}

public enum Base32 {
    private static let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")

    public static func encode(_ data: Data) -> String {
        var output = "", buffer = 0, bits = 0
        for byte in data {
            buffer = (buffer << 8 | Int(byte)) & 0xFFFF; bits += 8
            while bits >= 5 { bits -= 5; output.append(alphabet[buffer >> bits & 31]) }
        }
        if bits > 0 { output.append(alphabet[buffer << (5 - bits) & 31]) }
        return output
    }

    /// Ignore les espaces, les tirets et la casse. `nil` si un autre caractère apparaît.
    public static func decode(_ text: String) -> Data? {
        var output = Data(), buffer = 0, bits = 0
        for character in text.uppercased() where !" -=\n\t".contains(character) {
            guard let value = alphabet.firstIndex(of: character) else { return nil }
            buffer = (buffer << 5 | value) & 0xFFFF; bits += 5
            if bits >= 8 { bits -= 8; output.append(UInt8(buffer >> bits & 255)) }
        }
        return output.isEmpty ? nil : output
    }
}
