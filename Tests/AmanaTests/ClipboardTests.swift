import AppKit
import XCTest
@testable import Amana
import AmanaCore

@MainActor
final class ClipboardTests: XCTestCase {
    private func makeModel() -> AppModel {
        // Le modèle lit le dossier du coffre au démarrage : on l'envoie ailleurs.
        setenv("AMANA_DATA_DIR", FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path, 1)
        let model = AppModel()
        model.pasteboard = NSPasteboard.withUniqueName()
        return model
    }

    func testSecretIsConcealedThenCleared() {
        let model = makeModel()
        model.copy("secret")
        XCTAssertEqual(model.pasteboard.string(forType: .string), "secret")
        XCTAssertNotNil(model.pasteboard.types?.first { $0.rawValue == "org.nspasteboard.ConcealedType" })
        model.clearClipboard()
        XCTAssertNil(model.pasteboard.string(forType: .string))
    }

    func testNewerCopyIsKept() {
        let model = makeModel()
        model.copy("secret")
        model.pasteboard.clearContents()
        model.pasteboard.setString("texte de l'utilisateur", forType: .string)
        model.clearClipboard()
        XCTAssertEqual(model.pasteboard.string(forType: .string), "texte de l'utilisateur")
    }

    func testClearsByItself() async throws {
        let model = makeModel(), delay = Preferences.shared.clearAfter
        defer { Preferences.shared.clearAfter = delay }
        Preferences.shared.clearAfter = 1
        model.copy("secret")
        try await Task.sleep(for: .seconds(1.5))
        XCTAssertNil(model.pasteboard.string(forType: .string))
    }
}
