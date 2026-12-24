import AppKit
import AmanaCore

/// Déclare le relais auprès des navigateurs et prépare le dossier de l'extension.
struct BrowserLink: Identifiable {
    let name: String
    let bundleID: String
    /// Dossier du navigateur dans Application Support.
    let folder: String
    var id: String { bundleID }

    static let all = [
        BrowserLink(name: "Google Chrome", bundleID: "com.google.Chrome", folder: "Google/Chrome"),
        BrowserLink(name: "Brave", bundleID: "com.brave.Browser", folder: "BraveSoftware/Brave-Browser"),
        BrowserLink(name: "Microsoft Edge", bundleID: "com.microsoft.edgemac", folder: "Microsoft Edge"),
        BrowserLink(name: "Chromium", bundleID: "org.chromium.Chromium", folder: "Chromium"),
        BrowserLink(name: "Vivaldi", bundleID: "com.vivaldi.Vivaldi", folder: "Vivaldi"),
    ]
    static var installed: [BrowserLink] { all.filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.bundleID) != nil } }

    /// Copie hors du paquet de l'app : le Finder peut ouvrir ce dossier et Chrome peut le charger.
    static var extensionFolder: URL { Product.dataFolder.appendingPathComponent("Extension", isDirectory: true) }

    private var manifest: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(folder).appendingPathComponent("NativeMessagingHosts/\(Product.hostName).json")
    }
    var isLinked: Bool { FileManager.default.fileExists(atPath: manifest.path) }

    static func manifestData(host: URL) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "name": Product.hostName, "description": "Relais d'\(Product.name)", "path": host.path, "type": "stdio",
            "allowed_origins": ["chrome-extension://\(Product.extensionID)/"],
        ], options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    func link() throws {
        guard let host = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent(Product.hostExecutable) else { return }
        // macOS lance parfois une app téléchargée depuis un dossier temporaire : ce chemin disparaîtrait au redémarrage.
        guard !host.path.contains("/AppTranslocation/") else { throw VaultError("Déplace d'abord \(Product.name) dans le dossier Applications, puis relance l'app.") }
        try FileManager.default.createDirectory(at: manifest.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Self.manifestData(host: host).write(to: manifest, options: .atomic)
        try Self.copyExtension()
    }

    func unlink() throws { try FileManager.default.removeItem(at: manifest) }

    static func copyExtension() throws {
        guard let source = Bundle.main.url(forResource: "extension", withExtension: nil) else { throw VaultError("L'extension est absente de l'app.") }
        try? FileManager.default.removeItem(at: extensionFolder)
        try FileManager.default.copyItem(at: source, to: extensionFolder)
    }

    /// Au lancement, met à jour les navigateurs déjà reliés : l'app a pu changer de dossier ou de version.
    static func refresh() {
        guard ProcessInfo.processInfo.environment["AMANA_DATA_DIR"] == nil else { return }
        for browser in all where browser.isLinked { try? browser.link() }
    }
}
