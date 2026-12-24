import AppKit
import SwiftUI
import AmanaCore

/// Propose d'enregistrer un mot de passe tapé dans le navigateur.
/// La fenêtre appartient à l'app : la page web ne peut ni la lire, ni la cacher, ni cliquer dessus.
@MainActor
final class SavePromptController {
    private let model: AppModel
    private var panel: NSPanel?
    private var timeout: Task<Void, Never>?

    init(model: AppModel) { self.model = model }

    func close() {
        timeout?.cancel()
        panel?.orderOut(nil)
        panel = nil
    }

    func show(_ capture: Capture, _ browser: Browser) {
        close()
        let view = NSHostingView(rootView: SavePromptView(capture: capture) { [weak self] answer in
            guard let self else { return }
            close()
            switch answer {
            case .later: break
            case .never:
                if let host = SiteMatcher.host(capture.origin) { model.attempt { try self.model.store.update { $0.neverSave.append(host) } } }
            case .save(let title, let username):
                var item = capture.existing.flatMap { self.model.store.item($0.id) } ?? Item(urls: [capture.origin])
                if capture.existing == nil { item.title = title; item.username = username }
                item.password = capture.password
                do { try model.store.save(item, source: browser.name); Toast.shared.show("Enregistré") } catch { NSAlert(error: error).runModal() }
            }
        }.tint(Theme.control))
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: view.fittingSize), styleMask: [.titled, .nonactivatingPanel, .utilityWindow, .fullSizeContentView], backing: .buffered, defer: false)
        panel.title = Product.name
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = view
        if let frame = NSScreen.main?.visibleFrame { panel.setFrameTopLeftPoint(NSPoint(x: frame.maxX - view.fittingSize.width - 16, y: frame.maxY - 16)) }
        panel.orderFrontRegardless()
        self.panel = panel
        timeout = Task { [weak self] in try? await Task.sleep(for: .seconds(60)); if !Task.isCancelled { self?.close() } }
    }
}

private struct SavePromptView: View {
    enum Answer { case save(title: String, username: String), later, never }
    let capture: Capture
    let answer: (Answer) -> Void
    @State private var title: String
    @State private var username: String

    init(capture: Capture, answer: @escaping (Answer) -> Void) {
        self.capture = capture; self.answer = answer
        _title = State(initialValue: SiteMatcher.host(capture.origin) ?? "")
        _username = State(initialValue: capture.username)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 36, height: 36).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(capture.existing == nil ? "Enregistrer cet accès ?" : "Mettre à jour le mot de passe ?").font(.headline)
                    Text(capture.origin).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            if let existing = capture.existing {
                Text("\(existing.title) · \(existing.username)").foregroundStyle(.secondary).lineLimit(1)
            } else {
                Grid(alignment: .leadingFirstTextBaseline, verticalSpacing: 8) {
                    GridRow { Text("Nom").foregroundStyle(.secondary); TextField("Nom", text: $title) }
                    GridRow { Text("Identifiant").foregroundStyle(.secondary); TextField("Identifiant", text: $username) }
                }.textFieldStyle(.roundedBorder)
            }
            HStack {
                if capture.existing == nil { Button("Jamais ici") { answer(.never) }.help("Ne plus proposer pour ce site") }
                Spacer()
                Button("Pas maintenant") { answer(.later) }
                Button(capture.existing == nil ? "Enregistrer" : "Mettre à jour") { answer(.save(title: title, username: username)) }.buttonStyle(.borderedProminent)
            }
        }
        .padding(16).frame(width: 380)
    }
}
