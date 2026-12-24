import CryptoKit
import Foundation

/// Code à usage unique basé sur l'heure (RFC 6238).
public struct TOTP: Equatable {
    public var secret: Data
    public var digits = 6
    public var period = 30
    public var algorithm = "SHA1"

    /// Accepte un secret en base 32 ou une adresse `otpauth://totp/…`.
    public init?(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.lowercased().hasPrefix("otpauth://") else {
            guard let secret = Base32.decode(text) else { return nil }
            self.secret = secret
            return
        }
        guard let parts = URLComponents(string: text), parts.host?.lowercased() == "totp" else { return nil }
        var values: [String: String] = [:]
        for item in parts.queryItems ?? [] { values[item.name.lowercased()] = item.value }
        guard let secret = values["secret"].flatMap(Base32.decode) else { return nil }
        self.secret = secret
        digits = values["digits"].flatMap(Int.init) ?? 6
        period = values["period"].flatMap(Int.init) ?? 30
        algorithm = values["algorithm"]?.uppercased() ?? "SHA1"
        guard (6...8).contains(digits), (5...300).contains(period), ["SHA1", "SHA256", "SHA512"].contains(algorithm) else { return nil }
    }

    public func code(at date: Date = Date()) -> String {
        let counter = withUnsafeBytes(of: UInt64(date.timeIntervalSince1970 / Double(period)).bigEndian) { Data($0) }
        let key = SymmetricKey(data: secret)
        let hash: Data = switch algorithm {
        case "SHA256": Data(HMAC<SHA256>.authenticationCode(for: counter, using: key))
        case "SHA512": Data(HMAC<SHA512>.authenticationCode(for: counter, using: key))
        default: Data(HMAC<Insecure.SHA1>.authenticationCode(for: counter, using: key))
        }
        let offset = Int(hash.last! & 15)
        let number = hash[offset..<offset + 4].reduce(UInt32(0)) { $0 << 8 | UInt32($1) } & 0x7FFF_FFFF
        let text = String(Int(number) % Int(pow(10, Double(digits))))
        return String(repeating: "0", count: digits - text.count) + text
    }

    public func remaining(at date: Date = Date()) -> Int { period - Int(date.timeIntervalSince1970) % period }
}
