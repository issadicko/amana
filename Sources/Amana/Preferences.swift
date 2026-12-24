import Combine
import Foundation
import AmanaCore

@MainActor
final class Preferences: ObservableObject {
    static let shared = Preferences()
    private let store = UserDefaults.standard

    /// Minutes sans clavier ni souris avant le verrouillage.
    @Published var lockAfter: Int { didSet { store.set(lockAfter, forKey: "lockAfter") } }
    /// Secondes avant d'effacer un secret du presse-papiers. 0 : jamais.
    @Published var clearAfter: Int { didSet { store.set(clearAfter, forKey: "clearAfter") } }
    /// « system », « light » ou « dark ».
    @Published var appearance: String { didSet { store.set(appearance, forKey: "appearance") } }
    @Published var offersToSave: Bool { didSet { store.set(offersToSave, forKey: "offersToSave") } }
    @Published var suggestsInPages: Bool { didSet { store.set(suggestsInPages, forKey: "suggestsInPages") } }
    @Published var checksSites: Bool { didSet { store.set(checksSites, forKey: "checksSites") } }
    @Published var runsSSHAgent: Bool { didSet { store.set(runsSSHAgent, forKey: "runsSSHAgent") } }
    @Published var rules: PasswordRules { didSet { store.set(try? JSONEncoder().encode(rules), forKey: "rules") } }
    @Published var shortcut: KeyCombo { didSet { store.set(try? JSONEncoder().encode(shortcut), forKey: "shortcut") } }

    private init() {
        store.register(defaults: ["lockAfter": 10, "clearAfter": 30, "appearance": "system", "offersToSave": true, "suggestsInPages": true, "checksSites": true])
        lockAfter = store.integer(forKey: "lockAfter")
        clearAfter = store.integer(forKey: "clearAfter")
        appearance = store.string(forKey: "appearance") ?? "system"
        offersToSave = store.bool(forKey: "offersToSave")
        suggestsInPages = store.bool(forKey: "suggestsInPages")
        checksSites = store.bool(forKey: "checksSites")
        runsSSHAgent = store.bool(forKey: "runsSSHAgent")
        rules = store.data(forKey: "rules").flatMap { try? JSONDecoder().decode(PasswordRules.self, from: $0) } ?? PasswordRules()
        shortcut = store.data(forKey: "shortcut").flatMap { try? JSONDecoder().decode(KeyCombo.self, from: $0) } ?? .search
    }
}
