import Foundation

/// Import et export au format CSV. Lit les exports de Chrome, Firefox, Safari, Bitwarden et 1Password.
public enum CSV {
    public static func parse(_ text: String) -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], field = "", quoted = false
        // « \r\n » est un seul Character en Swift, d'où les trois cas de fin de ligne.
        var characters = text.makeIterator(), next = characters.next()
        if next == "\u{FEFF}" { next = characters.next() }
        while let c = next {
            next = characters.next()
            if quoted {
                if c != "\"" { field.append(c) } else if next == "\"" { field.append("\""); next = characters.next() } else { quoted = false }
            } else if c == "\"" { quoted = true
            } else if c == "," { row.append(field); field = ""
            } else if c == "\n" || c == "\r\n" || c == "\r" {
                row.append(field); field = ""
                if row != [""] { rows.append(row) }
                row = []
            } else { field.append(c) }
        }
        row.append(field)
        if row != [""] { rows.append(row) }
        return rows
    }

    private static let columns: [(String, [String])] = [
        ("title", ["title", "name", "nom"]), ("url", ["url", "login_uri", "website", "site"]), ("username", ["username", "login_username", "identifiant"]),
        ("password", ["password", "login_password", "mot de passe"]), ("notes", ["notes", "note", "notesplain"]), ("totp", ["otpauth", "login_totp", "totp"]),
        ("tags", ["tags", "folder"]),
    ]

    public static func items(from text: String) throws -> [Item] {
        let rows = parse(text)
        guard let header = rows.first?.map({ $0.trimmingCharacters(in: .whitespaces).lowercased() }) else { throw VaultError("Ce fichier est vide.") }
        var index: [String: Int] = [:]
        for (field, names) in columns { index[field] = names.lazy.compactMap { header.firstIndex(of: $0) }.first }
        guard index["password"] != nil else { throw VaultError("Ce fichier n'a pas de colonne « password ». Exporte tes mots de passe au format CSV.") }
        return rows.dropFirst().compactMap { row in
            func value(_ field: String) -> String { index[field].flatMap { row.indices.contains($0) ? row[$0] : nil } ?? "" }
            // Bitwarden sépare plusieurs adresses par une virgule. Firefox ajoute une ligne « chrome://FirefoxAccounts ».
            let urls = value("url").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { SiteMatcher.host($0) != nil }
                .compactMap(SiteMatcher.origin)
            var item = Item(kind: value("password").isEmpty && urls.isEmpty ? .note : .login, title: value("title"), username: value("username"), password: value("password"), urls: urls)
            item.notes = value("notes"); item.totp = value("totp")
            item.tags = value("tags").split(whereSeparator: { ",;".contains($0) }).map { $0.trimmingCharacters(in: .whitespaces) }
            if item.title.isEmpty { item.title = urls.first.flatMap(SiteMatcher.host) ?? item.username }
            return item.title.isEmpty && item.password.isEmpty && item.notes.isEmpty ? nil : item
        }
    }

    public static func export(_ items: [Item]) -> String {
        func quote(_ text: String) -> String { "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        let rows = items.map { item -> [String] in
            // Le format CSV courant n'a pas de colonne pour un serveur : ces détails vont dans les notes.
            let extra = [item.connection, item.privateKey.isEmpty ? nil : item.privateKey].compactMap { $0 }
            return [item.title, item.urls.joined(separator: ","), item.username, item.password, item.totp, ([item.notes] + extra).filter { !$0.isEmpty }.joined(separator: "\n"),
                    item.tags.joined(separator: ";")]
        }
        return ([["title", "url", "username", "password", "totp", "notes", "tags"]] + rows).map { $0.map(quote).joined(separator: ",") }.joined(separator: "\n") + "\n"
    }
}
