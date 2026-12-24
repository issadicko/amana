import Foundation

/// Tout ce qui dépend du nom du produit. Info.plist, build-app.sh et le manifeste de l'extension le répètent.
public enum Product {
    public static let name = "Amana"
    public static let folder = "Amana"
    /// Nom que l'extension passe à `chrome.runtime.sendNativeMessage`.
    public static let hostName = "app.amana.host"
    public static let hostExecutable = "AmanaHost"
    /// Identifiant fixé par le champ `key` de `extension/manifest.json`.
    public static let extensionID = "cjhahfabkejmimhmejblnaicmnkaokin"

    /// `AMANA_DATA_DIR` sert aux essais : il isole l'app du vrai coffre.
    public static var dataFolder: URL {
        if let path = ProcessInfo.processInfo.environment["AMANA_DATA_DIR"] { return URL(fileURLWithPath: path, isDirectory: true) }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(folder, isDirectory: true)
    }
    public static var socketPath: String { dataFolder.appendingPathComponent("bridge.sock").path }
    public static var agentSocketPath: String { dataFolder.appendingPathComponent("agent.sock").path }
}

public struct VaultError: LocalizedError, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }

    public static let wrongPassword = VaultError("Mot de passe maître incorrect.")
    public static let wrongRecovery = VaultError("Code de secours incorrect.")
    public static let locked = VaultError("Le coffre est verrouillé.")
    public static let damaged = VaultError("Le fichier du coffre est abîmé ou a été modifié. Restaure une sauvegarde depuis le dossier « Sauvegardes ».")
}
