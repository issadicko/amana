import CryptoKit
import XCTest
@testable import AmanaCore

@MainActor
final class VaultTests: XCTestCase {
    private let password = "lanterne-cactus-violon"
    private var folder: URL!

    override func setUp() async throws { folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    /// 1 000 itérations : les tests ne mesurent pas la lenteur de la dérivation.
    private func makeStore() -> VaultStore { VaultStore(folder: folder, iterations: 1_000) }
    private func assertThrows(_ expected: VaultError, _ body: () async throws -> Void, line: UInt = #line) async {
        do { try await body(); XCTFail("Aucune erreur", line: line) } catch { XCTAssertEqual(error as? VaultError, expected, line: line) }
    }

    func testCreateLockUnlock() async throws {
        let store = makeStore()
        XCTAssertEqual(store.state, .missing)
        let code = try await store.create(password: password)
        try store.save(Item(title: "GitHub", username: "awa", password: "s3cret-unique"))
        store.lock()
        XCTAssertEqual(store.data, VaultData())

        let other = makeStore()
        XCTAssertEqual(other.state, .locked)
        await assertThrows(.wrongPassword) { try await other.unlock(password: "mauvais mot de passe") }
        try await other.unlock(password: password)
        XCTAssertEqual(other.items.map(\.password), ["s3cret-unique"])
        other.lock()
        await assertThrows(.wrongRecovery) { try other.unlock(recoveryCode: VaultCrypto.makeRecoveryCode()) }
        try other.unlock(recoveryCode: code.lowercased().replacingOccurrences(of: "-", with: " "))
        XCTAssertEqual(other.items.count, 1)
    }

    func testFileHidesEverythingAndIsPrivate() async throws {
        let store = makeStore()
        _ = try await store.create(password: password)
        try store.save(Item(title: "TitreReconnaissable", username: "utilisateur-visible", password: "motdepasse-visible", urls: ["https://site-visible.test"]))
        let text = String(decoding: try Data(contentsOf: store.fileURL), as: UTF8.self)
        for word in ["TitreReconnaissable", "utilisateur-visible", "motdepasse-visible", "site-visible"] {
            XCTAssertFalse(text.contains(word))
            XCTAssertFalse(text.contains(Data(word.utf8).base64EncodedString().dropLast(4)))
        }
        let mode = try FileManager.default.attributesOfItem(atPath: store.fileURL.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
        // Aucun fichier temporaire ne reste.
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix(".") }, [])
    }

    func testTamperingIsDetected() async throws {
        let store = makeStore()
        _ = try await store.create(password: password)
        var file = try JSONDecoder().decode(VaultFile.self, from: Data(contentsOf: store.fileURL))
        file.payload[file.payload.count / 2] ^= 1
        try JSONEncoder().encode(file).write(to: store.fileURL)
        let other = makeStore()
        await assertThrows(.damaged) { try await other.unlock(password: self.password) }
        XCTAssertEqual(other.state, .locked)
    }

    func testBlocksCannotMoveBetweenVaults() throws {
        let (first, key) = try VaultCrypto.create(password: password, recoveryCode: VaultCrypto.makeRecoveryCode(), payload: Data("a".utf8), iterations: 1_000)
        var moved = first
        moved.id = UUID()
        XCTAssertThrowsError(try VaultCrypto.payload(of: moved, key: key))
        XCTAssertThrowsError(try VaultCrypto.key(of: moved, password: password))
    }

    func testChangePassword() async throws {
        let store = makeStore(), new = "orage-tambour-écluse-9"
        let oldCode = try await store.create(password: password)
        try store.save(Item(title: "A", password: "p"))
        let newCode = try await store.changePassword(to: new)
        store.lock()
        await assertThrows(.wrongPassword) { try await store.unlock(password: self.password) }
        await assertThrows(.wrongRecovery) { try store.unlock(recoveryCode: oldCode) }
        // Le même « é » en deux caractères Unicode doit ouvrir le coffre.
        try await store.unlock(password: new.decomposedStringWithCanonicalMapping)
        XCTAssertEqual(store.items.count, 1)
        store.lock()
        try store.unlock(recoveryCode: newCode)
        XCTAssertEqual(store.items.count, 1)
    }

    func testWeakMasterPasswordIsRefused() async {
        for weak in ["court", "aaaaaaaaaaaaaaaa", "motdepasse123", "123456789012345"] {
            XCTAssertThrowsError(try VaultStore.check(newPassword: weak), weak)
        }
        XCTAssertNoThrow(try VaultStore.check(newPassword: password))
    }

    func testPasswordHistoryTrashAndBackup() async throws {
        let store = makeStore()
        _ = try await store.create(password: password)
        var item = Item(title: "A", password: "ancien")
        try store.save(item)
        item.password = "nouveau"
        try store.save(item)
        XCTAssertEqual(store.item(item.id)?.history.map(\.password), ["ancien"])
        try store.moveToTrash(item.id)
        XCTAssertTrue(store.items.isEmpty)
        try store.restore(item.id)
        XCTAssertEqual(store.items.count, 1)
        // Un accès supprimé depuis plus de 30 jours disparaît à l'ouverture.
        try store.update { $0.items[0].deletedAt = Date().addingTimeInterval(-31 * 86_400) }
        store.lock()
        try await store.unlock(password: password)
        XCTAssertTrue(store.data.items.isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.backupsURL.path).count, 1)
    }

    func testLockedStoreRefusesWrites() async throws {
        let store = makeStore()
        _ = try await store.create(password: password)
        store.lock()
        XCTAssertThrowsError(try store.save(Item(title: "A")))
    }

    // MARK: Extension

    private let chrome = Browser(id: "EQHXZ8M8AV/com.google.Chrome", name: "Google Chrome", isSigned: true)

    private func makeBridge() async throws -> (VaultStore, Bridge, Item) {
        let store = makeStore()
        _ = try await store.create(password: password)
        try store.approve(chrome)
        let item = Item(title: "Boutique", username: "awa", password: "secret-boutique", urls: ["https://boutique.test"])
        try store.save(item)
        return (store, Bridge(store: store), item)
    }

    func testUnknownBrowserGetsNothing() async throws {
        let (_, bridge, item) = try await makeBridge()
        var asked: Browser?
        bridge.requestApproval = { asked = $0 }
        let stranger = Browser(id: "inconnu", name: "Inconnu", isSigned: false)
        let captured = bridge.handle(BridgeRequest(type: "capture", url: "https://boutique.test", password: "x"), from: stranger)
        XCTAssertEqual(captured.error, "approval")
        XCTAssertNil(asked, "Une page ne doit pas déclencher la demande d'autorisation")
        let answer = bridge.handle(BridgeRequest(type: "credentials", url: "https://boutique.test", id: item.id), from: stranger)
        XCTAssertEqual(answer.error, "approval")
        XCTAssertNil(answer.password)
        XCTAssertNil(asked)
        XCTAssertEqual(bridge.handle(BridgeRequest(type: "suggest", url: "https://boutique.test"), from: stranger).error, "approval")
        XCTAssertNil(asked)
        XCTAssertEqual(bridge.handle(BridgeRequest(type: "status"), from: stranger).error, "approval")
        XCTAssertEqual(asked, stranger)
    }

    func testCredentialsOnlyForSavedSite() async throws {
        let (store, bridge, item) = try await makeBridge()
        let good = bridge.handle(BridgeRequest(type: "credentials", url: "https://www.boutique.test/connexion", id: item.id), from: chrome)
        XCTAssertEqual(good.password, "secret-boutique")
        XCTAssertEqual(store.data.log.last?.action, .filled)
        for url in ["https://boutique.test.pirate.net", "https://faussboutique.test", "http://boutique.test", "https://boutique.test:8443", "javascript:alert(1)"] {
            let bad = bridge.handle(BridgeRequest(type: "credentials", url: url, id: item.id), from: chrome)
            XCTAssertEqual(bad.error, "denied", url)
            XCTAssertNil(bad.password, url)
        }
    }

    func testListsNeverContainSecrets() async throws {
        let (_, bridge, _) = try await makeBridge()
        for request in [BridgeRequest(type: "matches", url: "https://boutique.test"), BridgeRequest(type: "search", query: "bou")] {
            let answer = bridge.handle(request, from: chrome)
            XCTAssertEqual(answer.items?.count, 1)
            XCTAssertFalse(String(decoding: try JSONEncoder().encode(answer), as: UTF8.self).contains("secret-boutique"))
        }
    }

    func testLockedVaultAnswersNothing() async throws {
        let (store, bridge, item) = try await makeBridge()
        XCTAssertTrue(bridge.handle(BridgeRequest(type: "lock"), from: chrome).ok)
        XCTAssertEqual(store.state, .locked)
        XCTAssertEqual(bridge.handle(BridgeRequest(type: "credentials", url: "https://boutique.test", id: item.id), from: chrome).error, "locked")
    }

    func testOldVaultStillOpens() throws {
        let old = #"{"items":[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","kind":"login","title":"A"}],"log":[],"browsers":[],"neverSave":["a.test"]}"#
        let data = try JSONDecoder().decode(VaultData.self, from: Data(old.utf8))
        XCTAssertEqual(data.items.first?.title, "A")
        XCTAssertEqual(data.neverSave, ["a.test"])
        XCTAssertTrue(data.generated.isEmpty)
    }

    func testGeneratedPasswordIsKeptUntilSaved() async throws {
        let (store, bridge, item) = try await makeBridge()
        let password = try XCTUnwrap(bridge.handle(BridgeRequest(type: "generate", url: "https://boutique.test/compte", limit: 12), from: chrome).password)
        XCTAssertEqual(password.count, 12)
        XCTAssertEqual(store.data.generated.map(\.password), [password])
        XCTAssertEqual(store.data.generated.map(\.origin), ["https://boutique.test"])
        XCTAssertEqual(bridge.handle(BridgeRequest(type: "generate", url: "https://boutique.test", limit: 6), from: chrome).error, "denied")
        var changed = item
        changed.password = password
        try store.save(changed)
        XCTAssertTrue(store.data.generated.isEmpty)
    }

    func testSuggestionsCanBeTurnedOff() async throws {
        let (_, bridge, _) = try await makeBridge()
        XCTAssertEqual(bridge.handle(BridgeRequest(type: "suggest", url: "https://boutique.test"), from: chrome).items?.count, 1)
        bridge.suggestsInPages = { false }
        XCTAssertEqual(bridge.handle(BridgeRequest(type: "suggest", url: "https://boutique.test"), from: chrome).error, "off")
    }

    func testPasswordChangeFindsTheRightAccount() async throws {
        let (store, bridge, _) = try await makeBridge()
        let second = Item(title: "Boutique 2", username: "koffi", password: "ancien-koffi", urls: ["https://boutique.test"])
        try store.save(second)
        var proposal: Capture?
        bridge.proposeSave = { capture, _ in proposal = capture }
        _ = bridge.handle(BridgeRequest(type: "capture", url: "https://boutique.test", username: "", password: "nouveau", current: "ancien-koffi"), from: chrome)
        XCTAssertEqual(proposal?.existing?.id, second.id)
    }

    func testSharedAccountAcrossSubdomains() async throws {
        let (store, bridge, _) = try await makeBridge()
        let directory = Item(title: "Compte AD", username: "awa", password: "ad-1", urls: ["https://rh.example.com"])
        try store.save(directory)
        var proposal: Capture?
        bridge.proposeSave = { capture, _ in proposal = capture }
        func capture(_ url: String, _ password: String) {
            proposal = nil
            _ = bridge.handle(BridgeRequest(type: "capture", url: url, username: "awa", password: password), from: chrome)
        }
        capture("https://mail.example.com", "ad-1")
        XCTAssertEqual(proposal?.shared?.id, directory.id)
        XCTAssertNil(proposal?.existing)
        // Un autre mot de passe sur un sous-domaine : c'est un autre compte.
        capture("https://crm.example.com", "autre")
        XCTAssertNil(proposal?.shared)
        // Le même mot de passe tapé sur un autre domaine ne propose jamais le partage : ce peut être un faux site.
        capture("https://example.com.pirate.net", "ad-1")
        XCTAssertNil(proposal?.shared)

        // Accès valable partout : un autre mot de passe ne doit pas écraser celui de l'AD sans choix.
        var wide = directory
        wide.urls = ["https://example.com"]
        try store.save(wide)
        capture("https://crm.example.com", "autre")
        XCTAssertEqual(proposal?.existing?.id, directory.id)
        XCTAssertEqual(proposal?.servesOtherSites, true)
        // Une fois le compte séparé créé, il passe devant sur son site.
        let separate = Item(title: "CRM", username: "awa", password: "autre", urls: ["https://crm.example.com"])
        try store.save(separate)
        capture("https://crm.example.com", "autre")
        XCTAssertNil(proposal)
        capture("https://crm.example.com", "nouveau")
        XCTAssertEqual(proposal?.existing?.id, separate.id)
    }

    func testMisplacedPassword() async throws {
        let (store, bridge, item) = try await makeBridge()
        var warned: [String] = [], proposals = 0
        bridge.warnMisplaced = { warned.append("\($0.title) \($1)") }
        bridge.proposeSave = { _, _ in proposals += 1 }
        func ask(_ type: String, _ url: String, _ password: String = "secret-boutique") -> Bool? {
            bridge.handle(BridgeRequest(type: type, url: url, password: password), from: chrome).isMisplaced
        }
        // Le vrai site, ses sous-domaines et un mot de passe inconnu ne déclenchent rien.
        for url in ["https://boutique.test/login", "https://rh.boutique.test", "http://boutique.test"] { XCTAssertEqual(ask("check", url), false, url) }
        XCTAssertEqual(ask("check", "https://b0utique.test", "inconnu-du-coffre"), false)
        XCTAssertTrue(warned.isEmpty)

        for url in ["https://b0utique.test", "https://boutique.test.pirate.net"] { XCTAssertEqual(ask("check", url), true, url) }
        XCTAssertEqual(warned, ["Boutique b0utique.test", "Boutique boutique.test.pirate.net"])
        XCTAssertEqual(ask("recheck", "https://b0utique.test"), true)
        XCTAssertEqual(warned.count, 2, "« recheck » ne rouvre pas l'alerte")
        _ = ask("capture", "https://b0utique.test")
        XCTAssertEqual(proposals, 0, "Un faux site n'est pas proposé à l'enregistrement")

        try store.update { $0.trustedSites.append("b0utique.test") }
        XCTAssertEqual(ask("recheck", "https://b0utique.test"), false)
        _ = ask("capture", "https://b0utique.test")
        XCTAssertEqual(proposals, 1)
        bridge.checksSites = { false }
        XCTAssertEqual(ask("check", "https://boutique.test.pirate.net"), false)
        XCTAssertNotNil(store.item(item.id))
    }

    func testAutofillNeedsTheOption() async throws {
        let (store, bridge, item) = try await makeBridge()
        let request = BridgeRequest(type: "autofill", url: "https://boutique.test")
        XCTAssertNil(bridge.handle(request, from: chrome).password)
        var automatic = item
        automatic.autoFills = true
        try store.save(automatic)
        XCTAssertEqual(bridge.handle(request, from: chrome).password, "secret-boutique")
        XCTAssertEqual(bridge.handle(request, from: chrome).password, "secret-boutique")
        XCTAssertEqual(store.data.log.filter { $0.action == .filled }.count, 1, "Un rechargement n'ajoute pas de ligne")
        store.lock()
        XCTAssertEqual(bridge.handle(request, from: chrome).error, "locked")
    }

    func testAddSite() async throws {
        let store = makeStore()
        _ = try await store.create(password: password)
        let item = Item(title: "AD", username: "awa", password: "ad", urls: ["https://rh.example.com", "https://autre.test"])
        try store.save(item)
        try store.addSite("https://mail.example.com", to: item.id)
        XCTAssertEqual(store.item(item.id)?.urls, ["https://rh.example.com", "https://autre.test", "https://mail.example.com"])
        try store.addSite("https://example.com", to: item.id)
        XCTAssertEqual(store.item(item.id)?.urls, ["https://autre.test", "https://example.com"])
    }

    func testMergeKeepsEverything() async throws {
        let store = makeStore()
        _ = try await store.create(password: password)
        let first = Item(title: "RH", username: "awa", password: "ad", urls: ["https://rh.example.com"])
        var second = Item(title: "Mail", username: "awa", password: "ad", urls: ["https://mail.example.com"])
        second.notes = "note"; second.totp = "JBSWY3DPEHPK3PXP"
        try store.save(first); try store.save(second)
        try store.merge([second], into: first)
        XCTAssertEqual(store.items.map(\.urls), [["https://rh.example.com", "https://mail.example.com"]])
        XCTAssertEqual(store.items.first?.notes, "note")
        XCTAssertEqual(store.items.first?.totp, "JBSWY3DPEHPK3PXP")
        XCTAssertEqual(store.trash.map(\.id), [second.id])
    }

    func testCapture() async throws {
        let (store, bridge, item) = try await makeBridge()
        var proposals: [Capture] = []
        bridge.proposeSave = { capture, _ in proposals.append(capture) }
        func capture(_ url: String, _ username: String, _ password: String) {
            _ = bridge.handle(BridgeRequest(type: "capture", url: url, username: username, password: password), from: chrome)
        }
        capture("https://boutique.test/login", "awa", "secret-boutique")
        XCTAssertTrue(proposals.isEmpty, "Le compte est déjà enregistré")
        capture("https://boutique.test/login?jeton=1", "AWA", "changé")
        XCTAssertEqual(proposals.last?.existing?.id, item.id)
        XCTAssertEqual(proposals.last?.origin, "https://boutique.test")
        capture("https://autre.test", "awa", "x")
        XCTAssertNil(proposals.last?.existing)
        try store.update { $0.neverSave.append("autre.test") }
        capture("https://autre.test", "awa", "y")
        XCTAssertEqual(proposals.count, 2)
    }
}
