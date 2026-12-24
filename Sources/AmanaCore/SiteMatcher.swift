import Foundation

/// Décide si un accès peut être rempli sur une page. C'est la protection contre l'hameçonnage : en cas de doute, la réponse est non.
public enum SiteMatcher {
    struct Site { var scheme: String, host: String, port: Int? }

    static func parse(_ text: String) -> Site? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let full = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard let url = URL(string: full), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              var host = url.host(percentEncoded: false)?.lowercased(), !host.isEmpty else { return nil }
        if host.hasSuffix(".") { host.removeLast() }
        let standard = scheme == "https" ? 443 : 80
        return Site(scheme: scheme, host: host, port: url.port == standard ? nil : url.port)
    }

    /// Hôte sans « www. », avec son port s'il est inhabituel.
    public static func host(_ text: String) -> String? {
        guard let site = parse(text) else { return nil }
        return bare(site.host) + (site.port.map { ":\($0)" } ?? "")
    }

    /// Adresse à enregistrer pour une page : sans chemin ni paramètres, qui contiennent parfois des jetons.
    public static func origin(_ text: String) -> String? {
        guard let site = parse(text) else { return nil }
        return "\(site.scheme)://\(site.host)" + (site.port.map { ":\($0)" } ?? "")
    }

    private static func bare(_ host: String) -> String { host.hasPrefix("www.") && host.filter({ $0 == "." }).count > 1 ? String(host.dropFirst(4)) : host }

    private static func isAddress(_ host: String) -> Bool { host.contains(":") || host.split(separator: ".").allSatisfy { Int($0) != nil } }

    /// Domaine commun à plusieurs sous-domaines : `rh.example.com` et `mail.example.com` donnent `example.com`.
    /// Sert à proposer un regroupement, que l'utilisateur confirme. Ne décide jamais seul d'un remplissage.
    public static func domain(_ text: String) -> String? {
        guard let site = parse(text), !isAddress(site.host) else { return nil }
        let labels = site.host.split(separator: ".")
        // « entreprise.co.uk » ou « ministere.gov.bf » : le nom utile est le troisième en partant de la fin.
        let shared: Set<Substring> = ["co", "com", "gov", "gouv", "org", "net", "ac", "edu", "go", "or", "ne", "mil", "asso"]
        let count = labels.count >= 2 && labels.last!.count == 2 && shared.contains(labels[labels.count - 2]) ? 3 : 2
        return labels.count >= count ? labels.suffix(count).joined(separator: ".") : nil
    }

    /// Adresse qui couvre tout le domaine d'une page. `nil` si la page utilise un port particulier.
    public static func wholeDomain(_ text: String) -> String? {
        guard let site = parse(text), site.port == nil, let domain = domain(text) else { return nil }
        return "\(site.scheme)://\(domain)"
    }

    /// Même identifiant, même mot de passe, même domaine : un compte d'entreprise (Active Directory, LDAP) enregistré plusieurs fois.
    public static func duplicates(of item: Item, in items: [Item]) -> [Item] {
        let domains = Set(item.urls.compactMap(domain))
        guard item.kind == .login, item.deletedAt == nil, !item.username.isEmpty, !item.password.isEmpty, !domains.isEmpty else { return [] }
        return items.filter { other in
            other.id != item.id && other.kind == .login && other.deletedAt == nil && other.password == item.password
                && other.username.caseInsensitiveCompare(item.username) == .orderedSame
                && !domains.isDisjoint(with: other.urls.compactMap(domain))
                // Deux secrets différents : ce sont deux comptes.
                && (other.totp.isEmpty || item.totp.isEmpty || other.totp == item.totp)
        }
    }

    /// `example.com` couvre `login.example.com`. L'inverse est faux, et `example.com.pirate.net` est refusé.
    /// Un accès en https n'est jamais rempli sur une page en http.
    public static func matches(saved: String, page: String) -> Bool {
        guard let saved = parse(saved), let page = parse(page) else { return false }
        guard page.scheme == "https" || saved.scheme == "http", saved.port == page.port else { return false }
        let host = bare(saved.host)
        if page.host == saved.host || page.host == host { return true }
        guard host.contains("."), !isAddress(host) else { return false }
        return page.host.hasSuffix("." + host)
    }

    public static func matches(_ item: Item, page: String) -> Bool {
        item.kind != .note && item.deletedAt == nil && item.urls.contains { matches(saved: $0, page: page) }
    }

    /// Accès dont ce mot de passe est tapé ailleurs que sur son site. `nil` si tout va bien.
    /// Un autre sous-domaine du même domaine est normal : un compte d'entreprise sert souvent partout.
    public static func misplacedOwner(of password: String, on page: String, in items: [Item]) -> Item? {
        // Trop court, un mot de passe ressemble au début d'un autre.
        guard password.count >= 6, let site = parse(page) else { return nil }
        let owners = items.filter { $0.kind == .login && $0.deletedAt == nil && $0.password == password && !$0.urls.isEmpty }
        let isHome = owners.contains { owner in
            owner.urls.contains { url in
                parse(url)?.host == site.host || matches(saved: url, page: page) || (domain(url) != nil && domain(url) == domain(page))
            }
        }
        return isHome ? nil : owners.first
    }

    /// Accès à remplir sans clic. Règle plus stricte que `matches` : hôte exact, page chiffrée ou locale, un seul candidat.
    public static func automaticItem(for page: String, in items: [Item]) -> Item? {
        guard let site = parse(page), site.scheme == "https" || ["localhost", "127.0.0.1", "[::1]", "::1"].contains(site.host) else { return nil }
        let target = host(page)
        let found = items.filter { item in
            item.autoFills && item.kind == .login && item.deletedAt == nil && !item.password.isEmpty
                && item.urls.contains { host($0) == target && matches(saved: $0, page: page) }
        }
        return found.count == 1 ? found[0] : nil
    }

    /// Accès utilisables sur une page. L'hôte exact passe devant, puis le dernier utilisé.
    public static func items(for page: String, in items: [Item]) -> [Item] {
        let target = host(page)
        func exact(_ item: Item) -> Bool { item.urls.contains { host($0) == target } }
        return items.filter { matches($0, page: page) }.sorted {
            if exact($0) != exact($1) { return exact($0) }
            return ($0.lastUsedAt ?? .distantPast) > ($1.lastUsedAt ?? .distantPast)
        }
    }
}
