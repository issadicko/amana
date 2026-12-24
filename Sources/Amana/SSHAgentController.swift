import AppKit
import Combine
import SwiftUI
import AmanaCore

/// Le programme qui parle à l'agent.
struct SSHProgram {
    /// Affichée à l'utilisateur. Le programme la choisit : elle informe, elle ne prouve rien.
    let command: String
    /// L'app d'où part la commande. `nil` pour une tâche de fond.
    let app: Browser?
}

struct SSHApproval: Identifiable {
    enum Answer { case refused, once, untilLock }
    let id: UUID
    let item: Item
    let purpose: SSHPurpose
    let program: SSHProgram
    let isForwarded: Bool
}

/// L'agent SSH : `ssh` et `git` lui demandent une signature, l'utilisateur accepte, la clé reste dans l'app.
@MainActor
final class SSHAgentController {
    private let model: AppModel
    private var listener: LocalListener?
    private var panel: NSPanel?
    private var pending: [(approval: SSHApproval, answer: (Bool) -> Void)] = []
    private var waiting: [UUID: (Bool) -> Void] = [:]
    /// Accords donnés jusqu'au verrouillage : un accès et une app.
    private var grants = Set<String>()
    /// Après un refus de déverrouiller, l'agent ne redemande rien avant cette date. Sinon une tâche de fond rouvrirait la fenêtre sans arrêt.
    private var quietUntil = Date.distantPast
    private var subscription: AnyCancellable?
    /// Montre la fenêtre du coffre. Renvoie `true` si elle était cachée.
    var showVault: () -> Bool = { false }
    var hideVault: () -> Void = {}
    private var openedVault = false

    init(model: AppModel) {
        self.model = model
        // Reporté : l'état publié n'est pas encore en place quand ce bloc s'exécute.
        subscription = model.store.$state.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] state in
            MainActor.assumeIsolated { if state == .unlocked { self?.finishWaiting(true) } else { self?.vaultLocked() } }
        }
    }

    func setRunning(_ isOn: Bool) {
        guard isOn != (listener != nil) else { return }
        guard isOn else { listener?.stop(); listener = nil; return }
        do { listener = try LocalListener(path: Product.agentSocketPath) { [weak self] in self?.serve($0) } } catch {
            model.alert = "L'agent SSH ne démarre pas : \(error.localizedDescription)"
        }
    }

    // MARK: Connexions (hors du fil principal)

    private nonisolated func serve(_ client: Int32) {
        guard let program = Peer.program(for: client) else { return }
        var isForwarded = false
        while let message = Frame.read(client, isSSH: true) {
            var reply = SSHAgentRequest.failure
            switch SSHAgentRequest(message) {
            case .bind(let value):
                isForwarded = isForwarded || value
                reply = SSHAgentRequest.success
            case .list:
                // Un coffre fermé donne une liste vide : `ssh` essaie alors ses propres fichiers.
                _ = ask(client) { $0.waitForVault($1, $2) }
                reply = onMain { SSHAgentRequest.identities($0.entries(program).map { ($0.key.blob, $0.item.title) }) }
            case .sign(let key, let data, let flags):
                guard let purpose = SSHPurpose(data, key: key), ask(client, { $0.waitForVault($1, $2) }) else { break }
                let forwarded = isForwarded
                guard ask(client, { $0.approve(key, purpose, program, forwarded, $1, $2) }) else { break }
                reply = onMain { $0.sign(key, data, flags, program) } ?? reply
            case .unsupported: break
            }
            guard Frame.write(reply, to: client, isSSH: true) else { return }
        }
    }

    private nonisolated func onMain<T>(_ body: @MainActor (SSHAgentController) -> T) -> T {
        DispatchQueue.main.sync { MainActor.assumeIsolated { body(self) } }
    }

    /// Pose une question à l'utilisateur et attend. Abandonne après une minute, ou dès que le programme s'arrête (⌃C).
    private nonisolated func ask(_ client: Int32, _ question: @escaping @MainActor (SSHAgentController, UUID, @escaping (Bool) -> Void) -> Void) -> Bool {
        let id = UUID(), done = DispatchSemaphore(value: 0)
        var isAccepted = false
        DispatchQueue.main.async { MainActor.assumeIsolated { question(self, id) { isAccepted = $0; done.signal() } } }
        let deadline = Date().addingTimeInterval(60)
        while done.wait(timeout: .now() + 0.25) == .timedOut {
            var byte: UInt8 = 0
            let isGone = recv(client, &byte, 1, MSG_PEEK | MSG_DONTWAIT) == 0
            guard isGone || Date() > deadline else { continue }
            onMain { $0.cancel(id) }
            done.wait()
            return false
        }
        return isAccepted
    }

    // MARK: Coffre

    private func waitForVault(_ id: UUID, _ answer: @escaping (Bool) -> Void) {
        if model.store.state == .unlocked { answer(true); return }
        guard model.store.state == .locked, listener != nil, Date() > quietUntil else { answer(false); return }
        waiting[id] = answer
        if showVault() { openedVault = true }
    }

    private func finishWaiting(_ isOpen: Bool) {
        let answers = waiting.values
        waiting = [:]
        // La fenêtre ne s'est ouverte que pour cette demande : on rend sa place au terminal.
        if isOpen, openedVault, !model.mustChangePassword { hideVault() }
        openedVault = false
        answers.forEach { $0(isOpen) }
    }

    /// L'utilisateur ferme la fenêtre sans déverrouiller : c'est un refus.
    func vaultWindowClosed() {
        guard !waiting.isEmpty else { return }
        quietUntil = Date().addingTimeInterval(120)
        finishWaiting(false)
    }

    private func vaultLocked() {
        grants = []
        let refused = pending
        pending = []
        closePanel()
        refused.forEach { $0.answer(false) }
    }

    private func cancel(_ id: UUID) {
        if let answer = waiting.removeValue(forKey: id) {
            quietUntil = Date().addingTimeInterval(120)
            answer(false)
        }
        guard let index = pending.firstIndex(where: { $0.approval.id == id }) else { return }
        let removed = pending.remove(at: index)
        if index == 0 { closePanel(); showNext() }
        removed.answer(false)
    }

    // MARK: Clés

    private func entries(_ program: SSHProgram) -> [SSHKeyring.Entry] {
        model.store.state == .unlocked ? SSHKeyring.entries(in: model.store.items, command: program.command) : []
    }

    private func sign(_ key: Data, _ data: Data, _ flags: UInt32, _ program: SSHProgram) -> Data? {
        guard let entry = entries(program).first(where: { $0.key.blob == key }) else { return nil }
        do {
            let signature = try entry.key.sign(data, flags: flags)
            // Écrit avant de répondre : aucune signature ne part sans sa ligne dans le journal.
            try model.store.recordUse(entry.item.id, .signed, source: program.app?.name ?? program.command)
            return SSHAgentRequest.signature(signature)
        } catch {
            model.alert = "« \(entry.item.title) » : \(error.localizedDescription)"
            return nil
        }
    }

    // MARK: Accord

    private func approve(_ key: Data, _ purpose: SSHPurpose, _ program: SSHProgram, _ isForwarded: Bool, _ id: UUID, _ answer: @escaping (Bool) -> Void) {
        guard let entry = entries(program).first(where: { $0.key.blob == key }) else { answer(false); return }
        let approval = SSHApproval(id: id, item: entry.item, purpose: purpose, program: program, isForwarded: isForwarded)
        if let grant = Self.grant(approval), grants.contains(grant) { answer(true); return }
        #if DEBUG
        // Essais automatisés, sur un coffre fictif seulement.
        let environment = ProcessInfo.processInfo.environment
        if environment["AMANA_DATA_DIR"] != nil, let choice = environment["AMANA_DEMO_SSH"], choice != "ask" { answer(choice == "accept"); return }
        #endif
        pending.append((approval, answer))
        if pending.count == 1 { showNext() }
    }

    /// Un accord durable demande une app connue. Il ne couvre jamais une demande venue d'un serveur distant.
    private static func grant(_ approval: SSHApproval) -> String? {
        guard !approval.isForwarded, let app = approval.program.app else { return nil }
        return "\(approval.item.id)|\(app.id)"
    }

    private func closePanel() {
        panel?.orderOut(nil)
        panel = nil
    }

    private func showNext() {
        guard let approval = pending.first?.approval else { return }
        let view = NSHostingView(rootView: SSHApprovalView(approval: approval, canRemember: Self.grant(approval) != nil) { [weak self] in self?.reply($0, to: approval) }.tint(Theme.control))
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: view.fittingSize), styleMask: [.titled, .nonactivatingPanel, .utilityWindow, .fullSizeContentView], backing: .buffered, defer: false)
        panel.title = "Demande SSH"
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        // La fenêtre ne prend pas le clavier : une touche tapée dans le terminal ne peut pas accepter par accident.
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = view
        if let frame = NSScreen.main?.visibleFrame { panel.setFrameTopLeftPoint(NSPoint(x: frame.midX - view.fittingSize.width / 2, y: frame.maxY - 16)) }
        panel.orderFrontRegardless()
        self.panel = panel
    }

    private func reply(_ choice: SSHApproval.Answer, to approval: SSHApproval) {
        guard pending.first?.approval.id == approval.id else { return }
        let answer = pending.removeFirst().answer
        closePanel()
        if choice == .untilLock, let grant = Self.grant(approval) {
            grants.insert(grant)
            // Les demandes identiques déjà en attente profitent du même accord.
            let covered = pending.filter { Self.grant($0.approval) == grant }
            pending.removeAll { Self.grant($0.approval) == grant }
            covered.forEach { $0.answer(true) }
        }
        answer(choice != .refused)
        showNext()
    }
}

struct SSHApprovalView: View {
    let approval: SSHApproval
    let canRemember: Bool
    let answer: (SSHApproval.Answer) -> Void

    private var purpose: String {
        switch approval.purpose {
        case .login(let user): "Se connecter en tant que « \(user) »"
        case .content(let namespace): namespace == "git" ? "Signer un commit ou un tag git" : "Signer un contenu (« \(namespace) »)"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label { Text("Utiliser la clé « \(approval.item.title) » ?").font(.title3.weight(.semibold)).lineLimit(2) } icon: { Image(systemName: "key.horizontal.fill").foregroundStyle(Theme.accentText) }
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 6) {
                GridRow { Text("But").foregroundStyle(.secondary); Text(purpose).lineLimit(3).fixedSize(horizontal: false, vertical: true) }
                if approval.item.environment != .none { GridRow { Text("Environnement").foregroundStyle(.secondary); EnvironmentBadge(environment: approval.item.environment) } }
                GridRow { Text("App").foregroundStyle(.secondary); Text(approval.program.app?.name ?? "Tâche de fond, sans app visible") }
                if !approval.program.command.isEmpty {
                    GridRow { Text("Commande").foregroundStyle(.secondary); Text(approval.program.command).font(.system(.callout, design: .monospaced)).lineLimit(3).truncationMode(.middle) }
                }
            }
            if approval.isForwarded {
                Label("La demande vient d'un serveur distant, par une connexion « ssh ‑A ». Accepte seulement si tu viens de lancer une commande sur ce serveur.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.bad).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("Refuser") { answer(.refused) }
                Spacer()
                if canRemember { Button("Jusqu'au verrouillage") { answer(.untilLock) }.help("Ne plus demander pour cette clé et cette app tant que le coffre est ouvert") }
                Button("Autoriser") { answer(.once) }.buttonStyle(.borderedProminent)
            }
        }
        .padding(18).frame(width: 460)
    }
}
