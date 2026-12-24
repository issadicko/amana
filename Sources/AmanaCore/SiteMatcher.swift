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
