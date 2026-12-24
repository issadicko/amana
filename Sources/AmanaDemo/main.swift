// Crée un coffre fictif dans AMANA_DATA_DIR. Mot de passe maître : voir `demoPassword`.
import Foundation
import AmanaCore

let demoPassword = "lanterne-cactus-violon-orage"
guard ProcessInfo.processInfo.environment["AMANA_DATA_DIR"] != nil else {
    print("Définis AMANA_DATA_DIR : cette commande refuse de toucher au vrai coffre.")
    exit(1)
}

func day(_ offset: Double) -> Date { Date().addingTimeInterval(offset * 86_400) }

let store = await VaultStore(folder: Product.dataFolder)
_ = try await store.create(password: demoPassword)
var rules = PasswordRules()
var items: [Item] = []
func add(_ kind: Item.Kind, _ title: String, _ user: String, _ password: String, _ urls: [String] = [], _ edit: (inout Item) -> Void = { _ in }) {
    var item = Item(kind: kind, title: title, username: user, password: password, urls: urls)
    edit(&item)
    items.append(item)
}
add(.login, "Boutique (essai)", "awa@exemple.test", "Fictif-Boutique-2026!", ["http://localhost:8791"]) { $0.totp = "JBSWY3DPEHPK3PXP"; $0.environment = .development; $0.autoFills = true }
add(.login, "GitHub", "awa-demo", rules.generate(), ["https://github.com"]) { $0.isFavorite = true; $0.totp = "JBSWY3DPEHPK3PXP"; $0.lastUsedAt = day(-0.1); $0.tags = ["code"] }
add(.login, "Messagerie", "awa@exemple.test", "bonjour2024", ["https://mail.exemple.test"]) { $0.lastUsedAt = day(-1) }
add(.login, "Forum", "awa", "bonjour2024", ["https://forum.exemple.test"])
add(.login, "Banque", "00451278", rules.generate(), ["https://banque.exemple.test"]) { $0.passwordChangedAt = day(-420); $0.isFavorite = true }
add(.server, "Serveur web 1", "deploy", rules.generate()) { $0.host = "10.20.0.11"; $0.environment = .production; $0.expiresAt = day(6); $0.tags = ["paiement"]; $0.isFavorite = true }
add(.server, "Serveur de recette", "deploy", rules.generate()) { $0.host = "recette.exemple.test"; $0.port = "2222"; $0.environment = .staging }
add(.database, "Base commandes", "app_orders", rules.generate()) { $0.host = "db1.exemple.test"; $0.port = "5432"; $0.database = "orders"; $0.environment = .production; $0.tags = ["paiement"] }
add(.apiKey, "Passerelle SMS", "client-482", rules.generate(), ["https://api.sms.exemple.test"]) { $0.expiresAt = day(-3); $0.environment = .production }
add(.note, "Code du portail", "", "") { $0.notes = "Bâtiment B, digicode 4 chiffres : demander à l'accueil." }
if ProcessInfo.processInfo.environment["AMANA_DEMO_SET"] == "perso" {
    // Coffre d'un particulier, pour les images du site.
    items = []
    add(.login, "Banque", "00451278", rules.generate(), ["https://banque.exemple.com"]) { $0.isFavorite = true; $0.tags = ["argent"] }
    add(.login, "Boutique Awa", "awa@exemple.com", rules.generate(), ["https://boutique-awa.exemple"]) { $0.totp = "JBSWY3DPEHPK3PXP"; $0.lastUsedAt = day(-0.2); $0.isFavorite = true; $0.tags = ["achats"] }
    add(.login, "École des enfants", "famille.traore", rules.generate(), ["https://ecole.exemple.com"]) { $0.tags = ["famille"] }
    add(.login, "Électricité", "awa@exemple.com", "bonjour2024", ["https://electricite.exemple.com"]) { $0.tags = ["maison"] }
    add(.login, "Impôts", "2 84 05 11", rules.generate(), ["https://impots.exemple.com"]) { $0.expiresAt = day(9); $0.tags = ["argent"] }
    add(.login, "Messagerie", "awa@exemple.com", rules.generate(), ["https://mail.exemple.com"]) { $0.isFavorite = true }
    add(.login, "Musique", "awa@exemple.com", "bonjour2024", ["https://musique.exemple.com"])
    add(.note, "Code du portail", "", "") { $0.notes = "Bâtiment B." ; $0.tags = ["maison"] }
    add(.login, "Santé", "awa.traore", rules.generate(), ["https://sante.exemple.com"]) { $0.tags = ["famille"] }
    add(.server, "Wifi du salon", "admin", rules.generate()) { $0.host = "192.168.1.1"; $0.tags = ["maison"] }
}
// Une vraie clé privée, pour essayer l'agent SSH.
if let path = ProcessInfo.processInfo.environment["AMANA_DEMO_KEY"] {
    add(.server, "Serveur d'essai", NSUserName(), "") { $0.host = "127.0.0.1"; $0.port = "2299"; $0.privateKey = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""; $0.environment = .staging }
    for n in 1...7 { add(.server, "Autre clé \(n)", "deploy", "") { $0.host = "10.0.0.\(n)"; $0.privateKey = SSHKey.generate() } }
}
let demo = items
// Autorise d'avance un navigateur d'essai non signé, désigné par l'empreinte de son code (`codesign -dvvv`, ligne CDHash).
let browser = ProcessInfo.processInfo.environment["AMANA_DEMO_BROWSER"].map { Browser(id: "empreinte/\($0)", name: "Navigateur d'essai", isSigned: false) }
try await store.update { $0.items = demo; $0.browsers = [browser].compactMap { $0 } }
print("Coffre fictif créé dans \(Product.dataFolder.path). Mot de passe maître : \(demoPassword)")
