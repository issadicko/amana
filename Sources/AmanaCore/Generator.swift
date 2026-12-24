import Foundation

/// `randomElement` et `Int.random` s'appuient sur le générateur cryptographique du système.
public struct PasswordRules: Codable, Equatable {
    public enum Mode: String, Codable, CaseIterable { case characters, words }
    public var mode = Mode.characters
    public var length = 20
    public var words = 7
    public var uppercase = true
    public var digits = true
    public var symbols = true
    /// Retire les caractères qu'on confond à la lecture : l, I, 1, O, 0.
    public var avoidsLookalikes = true
    public init() {}

    var groups: [[Character]] {
        var groups = ["abcdefghijklmnopqrstuvwxyz"]
        if uppercase { groups.append("ABCDEFGHIJKLMNOPQRSTUVWXYZ") }
        if digits { groups.append("0123456789") }
        if symbols { groups.append("!@#$%&*-_=+?.") }
        return groups.map { $0.filter { !avoidsLookalikes || !"lI1O0o".contains($0) } }
    }

    public func generate() -> String {
        if mode == .words { return (0..<max(words, 3)).map { _ in WordList.french.randomElement()! }.joined(separator: "-") }
        // Une lettre de chaque groupe d'abord : beaucoup de sites l'exigent.
        var characters = groups.map { $0.randomElement()! }
        let all = groups.flatMap { $0 }
        while characters.count < max(length, 8) { characters.append(all.randomElement()!) }
        return String(characters.shuffled())
    }

    public var bits: Double {
        mode == .words ? Double(max(words, 3)) * log2(Double(WordList.french.count)) : Double(max(length, 8)) * log2(Double(groups.reduce(0) { $0 + $1.count }))
    }
}

/// Estime combien d'essais il faut pour deviner un mot de passe, en bits. L'estimation est prudente et ne remplace pas un vrai tirage au hasard.
public enum Strength {
    public enum Level: Int { case weak, fair, strong
        public var title: String { self == .weak ? "Faible" : self == .fair ? "Correct" : "Solide" }
    }

    private static let common = ["password", "motdepasse", "azerty", "qwerty", "admin", "bonjour", "welcome", "letmein", "changeme", "soleil", "doudou",
                                 "chouchou", "iloveyou", "secret", "root", "test", "orange", "football", "princess", "dragon", "monkey", "master"]

    public static func bits(_ password: String) -> Double {
        guard !password.isEmpty else { return 0 }
        var pool = 0.0
        if password.contains(where: \.isLowercase) { pool += 26 }
        if password.contains(where: \.isUppercase) { pool += 26 }
        if password.contains(where: \.isNumber) { pool += 10 }
        if password.contains(where: { !$0.isLetter && !$0.isNumber }) { pool += 20 }
        // Un caractère qui répète ou suit le précédent (aaa, 123, abc) n'apporte presque rien.
        let codes = password.unicodeScalars.map { Int($0.value) }
        var useful = 1.0
        for (a, b) in zip(codes, codes.dropFirst()) { useful += abs(a - b) <= 1 ? 0.25 : 1 }
        // Peu de caractères différents : « abababab » se devine vite.
        useful = min(useful, Double(Set(codes).count) * 1.8)
        // Un mot courant compte comme un seul caractère, même écrit « P@ssw0rd ».
        let plain = password.lowercased().map { ["@": "a", "4": "a", "0": "o", "1": "i", "3": "e", "$": "s", "5": "s"][$0] ?? $0 }
        for word in common where String(plain).contains(word) { useful -= Double(word.count - 1) }
        return max(useful, 1) * log2(max(pool, 2))
    }

    public static func level(_ password: String) -> Level {
        let bits = bits(password)
        return bits < 50 ? .weak : bits < 75 ? .fair : .strong
    }
}

/// Ce qui mérite une action sur un accès.
public enum Issue: Hashable {
    case expired, expiresSoon(days: Int), weak, reused(count: Int), old(days: Int)

    public var title: String {
        switch self {
        case .expired: "Expiré"
        case .expiresSoon(let days): days == 0 ? "Expire aujourd'hui" : "Expire dans \(days) j"
        case .weak: "Mot de passe faible"
        case .reused(let count): "Même mot de passe sur \(count) accès"
        case .old(let days): "Inchangé depuis \(days) jours"
        }
    }
    /// Un vieux mot de passe solide n'est pas un danger en soi : ce point reste une simple information.
    public var isSerious: Bool { switch self { case .old, .expiresSoon: false; default: true } }

    public static func find(in items: [Item], now: Date = Date()) -> [UUID: [Issue]] {
        var uses: [String: Int] = [:]
        for item in items where !item.password.isEmpty { uses[item.password, default: 0] += 1 }
        var result: [UUID: [Issue]] = [:]
        for item in items {
            var issues: [Issue] = []
            if let expiry = item.expiresAt {
                let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: now), to: Calendar.current.startOfDay(for: expiry)).day ?? 0
                if days < 0 { issues.append(.expired) } else if days <= 14 { issues.append(.expiresSoon(days: days)) }
            }
            if !item.password.isEmpty {
                if Strength.level(item.password) == .weak { issues.append(.weak) }
                if let count = uses[item.password], count > 1 { issues.append(.reused(count: count)) }
                let age = Int(now.timeIntervalSince(item.passwordChangedAt) / 86_400)
                if age > 365 { issues.append(.old(days: age)) }
            }
            if !issues.isEmpty { result[item.id] = issues }
        }
        return result
    }
}
