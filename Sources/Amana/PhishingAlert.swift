import AppKit
import AmanaCore
import SwiftUI

/// Prévient quand un mot de passe du coffre est tapé sur un autre site.
/// La fenêtre appartient à l'app : une fausse page ne peut ni la cacher ni la fermer.
@MainActor
final class PhishingAlertController {
    private let model: AppModel
    private var panel: NSPanel?

    init(model: AppModel) { self.model = model }

    func close() {
        panel?.orderOut(nil)
        panel = nil
    }

    func show(_ item: Item, on host: String) {
        close()
        let view = NSHostingView(rootView: PhishingAlertView(item: item, host: host) { [weak self] isTrusted in
            guard let self else { return }
            close()
            if isTrusted { model.attempt { try self.model.store.update { if !$0.trustedSites.contains(host) { $0.trustedSites.append(host) } } } }
        }.tint(Theme.control))
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: view.fittingSize), styleMask: [.titled, .nonactivatingPanel, .utilityWindow, .fullSizeContentView], backing: .buffered, defer: false)
        panel.title = "Alerte \(Product.name)"
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = view
        // En haut au centre : la proposition d'enregistrement, moins grave, reste à droite.
        if let frame = NSScreen.main?.visibleFrame { panel.setFrameTopLeftPoint(NSPoint(x: frame.midX - view.fittingSize.width / 2, y: frame.maxY - 16)) }
        panel.orderFrontRegardless()
        NSSound.beep()
        self.panel = panel
    }
}

struct PhishingAlertView: View {
    let item: Item
    let host: String
    let answer: (_ isTrusted: Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label { Text("Es-tu sur le bon site ?").font(.title3.weight(.semibold)) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.bad) }
            Text("Tu tapes le mot de passe de « \(item.title) » sur un autre site.").fixedSize(horizontal: false, vertical: true)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 6) {
                GridRow { Text("Page ouverte").foregroundStyle(.secondary); address(host).foregroundStyle(Theme.bad) }
                GridRow { Text("Site enregistré").foregroundStyle(.secondary); address(item.urls.first.flatMap(SiteMatcher.host) ?? "") }
            }
            Text("Compare les deux adresses. Si tu ne reconnais pas la première, ferme la page. Si tu as déjà envoyé le formulaire, change ce mot de passe sur le vrai site.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Je connais ce site") { answer(true) }.help("Ne plus avertir sur \(host)")
                Spacer()
                Button("Fermer l'alerte") { answer(false) }.buttonStyle(.borderedProminent)
            }
        }
        .padding(18).frame(width: 440)
    }

    /// Police fixe : « exemp1e » et « exemple » s'y distinguent mieux.
    private func address(_ text: String) -> some View {
        Text(text).font(.system(.body, design: .monospaced).weight(.medium)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
    }
}
