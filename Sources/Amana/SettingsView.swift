import AppKit
import ServiceManagement
import SwiftUI
import AmanaCore

struct SettingsView: View {
    @ObservedObject var preferences = Preferences.shared
    @ObservedObject var model: AppModel
    @ObservedObject var store: VaultStore
    @State var tab = "general"
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @State private var error: String?
    @State private var changesPassword = false
    @State private var usesAgent = SSHConfig().isLinked
    @State private var linked = Set(BrowserLink.all.filter(\.isLinked).map(\.id))

    var body: some View {
        TabView(selection: $tab) {
            general.tabItem { Label("Général", systemImage: "gearshape") }.tag("general")
            security.tabItem { Label("Sécurité", systemImage: "lock.shield") }.tag("security")
            browsers.tabItem { Label("Navigateurs", systemImage: "globe") }.tag("browsers")
            ssh.tabItem { Label("SSH", systemImage: "terminal") }.tag("ssh")
            vault.tabItem { Label("Données", systemImage: "externaldrive") }.tag("vault")
        }
        .formStyle(.grouped)
        .tint(Theme.control)
        .padding(.top, 12)
        .frame(width: 540, height: 520)
        .alert("Action impossible", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) { Button("OK") {} } message: { Text(error ?? "") }
        .sheet(isPresented: $changesPassword) { ChangePasswordView(model: model) { changesPassword = false } }
    }

    private func attempt(_ action: () throws -> Void) { do { try action() } catch { self.error = error.localizedDescription } }

    private var general: some View {
        Form {
            Section { LabeledContent("Recherche rapide") { ShortcutRecorder(combo: $preferences.shortcut) } }
            Section {
                Picker("Thème", selection: $preferences.appearance) { Text("Système").tag("system"); Text("Clair").tag("light"); Text("Sombre").tag("dark") }
                Toggle("Ouvrir \(Product.name) à l'ouverture de session", isOn: Binding(get: { opensAtLogin }, set: { enabled in
                    attempt { if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
                    opensAtLogin = SMAppService.mainApp.status == .enabled
                }))
            }
        }
    }

    private var security: some View {
        Form {
            Section {
                Picker("Verrouiller après", selection: $preferences.lockAfter) { ForEach([1, 5, 10, 30, 60, 240], id: \.self) { Text($0 < 60 ? "\($0) min" : "\($0 / 60) h").tag($0) } }
                Picker("Vider le presse-papiers après", selection: $preferences.clearAfter) { ForEach([15, 30, 60, 120], id: \.self) { Text("\($0) s").tag($0) }; Text("Jamais").tag(0) }
            } footer: { Text("Le coffre se verrouille aussi quand le Mac se met en veille ou verrouille sa session.").foregroundStyle(.secondary) }
            Section {
                Toggle("Ouvrir avec Touch ID", isOn: Binding(get: { store.hasTouchID }, set: { value in attempt { try store.setTouchID(value) } }))
                    .disabled(store.state != .unlocked || !(VaultCrypto.hasTouchID || store.hasTouchID))
                Button("Changer le mot de passe maître…") { changesPassword = true }.disabled(store.state != .unlocked)
            } footer: {
                if store.state != .unlocked { Text("Déverrouille le coffre pour changer ces réglages.").foregroundStyle(.secondary) }
                else if !VaultCrypto.hasTouchID { Text("Touch ID n'est pas disponible sur ce Mac en ce moment.").foregroundStyle(.secondary) }
                else { Text("Si quelqu'un ajoute une empreinte à ce Mac, Touch ID ne marche plus : réactive-le ici.").foregroundStyle(.secondary) }
            }
        }
    }

    private var browsers: some View {
        Form {
            Section {
                ForEach(BrowserLink.installed) { browser in
                    Toggle(browser.name, isOn: Binding(get: { linked.contains(browser.id) }, set: { value in
                        attempt { if value { try browser.link() } else { try browser.unlink() } }
                        linked = Set(BrowserLink.all.filter(\.isLinked).map(\.id))
                    }))
                }
                if BrowserLink.installed.isEmpty { Text("Aucun navigateur compatible trouvé.").foregroundStyle(.secondary) }
            } header: { Text("1. Relier un navigateur") }
            Section {
                Text("Dans le navigateur, ouvre la page **chrome://extensions** et active « Mode développeur ». Glisse ensuite le dossier « Extension » sur cette page.")
                HStack {
                    CopyButton(title: "Copier l'adresse", label: "Copier chrome://extensions") { model.copy("chrome://extensions", isSecret: false) }
                    Button("Afficher le dossier") { attempt { try BrowserLink.copyExtension(); NSWorkspace.shared.activateFileViewerSelecting([BrowserLink.extensionFolder]) } }
                }
            } header: { Text("2. Installer l'extension") }
            Section("Dans les pages") {
                Toggle("Proposer comptes et mots de passe sous les champs", isOn: $preferences.suggestsInPages)
                Toggle("Alerter si un mot de passe est tapé sur un autre site", isOn: $preferences.checksSites)
                Toggle("Proposer d'enregistrer les mots de passe tapés", isOn: $preferences.offersToSave)
            }
            if store.state == .unlocked {
                Section("Navigateurs autorisés") {
                    ForEach(store.data.browsers) { browser in
                        LabeledContent { Button("Retirer") { attempt { try store.revoke(browser) } } } label: {
                            Text(browser.name)
                            if !browser.isSigned { Text("Non signé").foregroundStyle(Theme.warning) }
                        }
                    }
                    if store.data.browsers.isEmpty { Text("Aucun. La demande apparaît à la première utilisation de l'extension.").foregroundStyle(.secondary) }
                }
                if !store.data.trustedSites.isEmpty {
                    Section("Sites sans alerte") {
                        ForEach(store.data.trustedSites, id: \.self) { host in
                            LabeledContent(host) { Button("Retirer") { attempt { try store.update { $0.trustedSites.removeAll { $0 == host } } } } }
                        }
                    }
                }
                if !store.data.neverSave.isEmpty {
                    Section("Sites jamais enregistrés") {
                        ForEach(store.data.neverSave, id: \.self) { host in
                            LabeledContent(host) { Button("Retirer") { attempt { try store.update { $0.neverSave.removeAll { $0 == host } } } } }
                        }
                    }
                }
            }
        }
    }

    private var ssh: some View {
        Form {
            Section {
                Toggle("Activer l'agent SSH", isOn: $preferences.runsSSHAgent)
            } footer: {
                Text("`ssh` et `git` se connectent avec les clés privées de tes accès « Serveur ». Amana te demande ton accord, signe, et la clé reste dans le coffre.").foregroundStyle(.secondary)
            }
            Section {
                LabeledContent("Fichier ~/.ssh/config") {
                    Button(usesAgent ? "Retirer" : "Relier") {
                        attempt { let config = SSHConfig(); if usesAgent { try config.unlink() } else { try config.link() } }
                        usesAgent = SSHConfig().isLinked
                    }
                }
                Text(SSHConfig().lines).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                if SSHConfig().hasOtherAgent { Label("Ton fichier déclare déjà un autre agent (IdentityAgent). S'il est placé plus haut, il passe avant Amana.", systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning) }
            } header: { Text("Relier ssh et git") } footer: {
                Text(usesAgent ? "Ces lignes sont dans ton fichier. Si Amana est fermée, `ssh` reprend tes clés habituelles." : "« Relier » ajoute ces lignes à la fin du fichier, sans changer le reste.").foregroundStyle(.secondary)
            }.disabled(!preferences.runsSSHAgent && !usesAgent)
            Section {
                LabeledContent("Signer les commits git") {
                    CopyButton(title: "Copier la commande", label: "Copier la commande SSH_AUTH_SOCK") { model.copy("export SSH_AUTH_SOCK=\"\(Product.agentSocketPath)\"", isSecret: false) }
                }
            } footer: { Text("La signature des commits ne lit pas ~/.ssh/config. Colle cette ligne dans ~/.zshrc si tu l'utilises.").foregroundStyle(.secondary) }
        }
    }

    private var vault: some View {
        Form {
            Section {
                Button("Importer un CSV…") { model.importCSV(); if model.alert != nil { model.showWindow() } }
                Button("Exporter en clair…") { model.exportCSV() }
            }.disabled(store.state != .unlocked)
            Section {
                Button("Afficher le fichier du coffre") { NSWorkspace.shared.activateFileViewerSelecting([store.fileURL]) }
                    .disabled(store.state == .missing)
            } footer: {
                Text("Ce fichier est chiffré : tu peux le copier sur une clé USB. Le dossier « Sauvegardes » garde une copie par jour d'utilisation, les dix dernières. Une copie s'ouvre avec le mot de passe maître de son époque.")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct ChangePasswordView: View {
    @ObservedObject var model: AppModel
    let close: () -> Void
    @State private var current = ""
    @State private var new = ""
    @State private var confirmation = ""
    @State private var error: String?
    @State private var isWorking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Changer le mot de passe maître").font(.headline)
            SecureField("Mot de passe actuel", text: $current)
            SecureField("Nouveau mot de passe", text: $new)
            SecureField("Répète le nouveau", text: $confirmation)
            StrengthBar(password: new)
            Text("Un nouveau code de secours remplacera l'ancien.").font(.callout).foregroundStyle(.secondary)
            if let error { Text(error).foregroundStyle(Theme.bad).fixedSize(horizontal: false, vertical: true) }
            HStack {
                if isWorking { ProgressView().controlSize(.small) }
                Spacer()
                Button("Annuler", role: .cancel, action: close).keyboardShortcut(.cancelAction)
                Button("Changer", action: change).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(isWorking)
            }
        }
        .textFieldStyle(.roundedBorder).padding(20).frame(width: 380)
    }

    private func change() {
        guard new == confirmation else { error = "Les deux nouveaux mots de passe sont différents."; return }
        isWorking = true
        Task {
            defer { isWorking = false }
            guard await model.store.verify(password: current) else { error = VaultError.wrongPassword.message; return }
            do {
                model.recoveryCode = try await model.store.changePassword(to: new)
                close()
                model.showWindow()
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct ShortcutRecorder: View {
    @Binding var combo: KeyCombo
    @State private var monitor: Any?

    var body: some View {
        Button { monitor == nil ? start() : stop() } label: { Text(monitor == nil ? combo.label : "Appuie sur les touches…").frame(minWidth: 130) }
            .onDisappear(perform: stop)
            .help("Clique, puis tape un raccourci avec ⌘, ⌃ ou ⌥. Échap annule.")
    }

    private func start() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated {
                if event.keyCode == 53 { stop() } else if let new = KeyCombo(event: event) { combo = new; stop() } else { NSSound.beep() }
            }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
