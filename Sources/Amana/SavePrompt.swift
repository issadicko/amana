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
            case .add(let url):
                guard let item = capture.shared else { return }
                do { try model.store.addSite(url, to: item.id, source: browser.name); Toast.shared.show("Site ajouté à « \(item.title) »") } catch { NSAlert(error: error).runModal() }
            case .save(let title, let username, let isSeparate):
                let existing = isSeparate ? nil : capture.existing.flatMap { self.model.store.item($0.id) }
                var item = existing ?? Item(title: title, username: username, urls: [capture.origin])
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

struct SavePromptView: View {
    enum Answer { case save(title: String, username: String, isSeparate: Bool), add(url: String), later, never }
    let capture: Capture
    let answer: (Answer) -> Void
    @State private var title: String
    @State private var username: String

    init(capture: Capture, answer: @escaping (Answer) -> Void) {
        self.capture = capture; self.answer = answer
        _title = State(initialValue: SiteMatcher.host(capture.origin) ?? "")
        _username = State(initialValue: capture.username.isEmpty ? capture.existing?.username ?? "" : capture.username)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 36, height: 36).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(headline).font(.headline)
                    Text(capture.origin).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            if let shared = capture.shared {
                Text("« \(shared.title) » a déjà cet identifiant et ce mot de passe. Un seul accès suffit : tu le changeras une fois pour tous ses sites.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else if let existing = capture.existing {
                Text("\(existing.title) · \(existing.username)").foregroundStyle(.secondary).lineLimit(1)
                if capture.servesOtherSites {
                    Text("Ce compte sert aussi sur d'autres sites. « Mettre à jour » change son mot de passe pour tous.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Grid(alignment: .leadingFirstTextBaseline, verticalSpacing: 8) {
                    GridRow { Text("Nom").foregroundStyle(.secondary); TextField("Nom", text: $title) }
                    GridRow { Text("Identifiant").foregroundStyle(.secondary); TextField("Identifiant", text: $username) }
                }.textFieldStyle(.roundedBorder)
            }
            if capture.shared != nil { sharedButtons } else { saveButtons }
        }
        .padding(16).frame(width: 380)
    }

    private var headline: String {
        capture.shared != nil ? "Même compte sur ce site ?" : capture.existing == nil ? "Enregistrer cet accès ?" : "Mettre à jour le mot de passe ?"
    }

    private var sharedButtons: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button("Compte séparé") { answer(.save(title: title, username: username, isSeparate: true)) }
                Spacer()
                Button("Pas maintenant") { answer(.later) }
                Button("Ajouter ce site") { answer(.add(url: capture.origin)) }.buttonStyle(.borderedProminent)
            }
            if let whole = SiteMatcher.wholeDomain(capture.origin), let domain = SiteMatcher.domain(capture.origin) {
                Button("Utiliser sur tout \(domain)") { answer(.add(url: whole)) }.buttonStyle(.link)
                    .help("Amana proposera ce compte sur tous les sous-domaines de \(domain).")
            }
        }
    }

    private var saveButtons: some View {
        HStack {
            if capture.servesOtherSites {
                Button("Compte séparé") { answer(.save(title: title, username: username, isSeparate: true)) }
                    .help("Ce site a son propre mot de passe. Les autres sites de cet accès gardent l'ancien.")
            }
            if capture.existing == nil { Button("Jamais ici") { answer(.never) }.help("Ne plus proposer pour ce site") }
            Spacer()
            Button("Pas maintenant") { answer(.later) }
            Button(capture.existing == nil ? "Enregistrer" : "Mettre à jour") { answer(.save(title: title, username: username, isSeparate: false)) }.buttonStyle(.borderedProminent)
        }
    }
}
