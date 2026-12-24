import SwiftUI
import AmanaCore

struct ItemEditor: View {
    @ObservedObject var model: AppModel
    @State var item: Item
    @State private var urls: String
    @State private var tags: String
    @State private var showsGenerator = false
    private let isNew: Bool

    init(model: AppModel, item: Item) {
        self.model = model
        _item = State(initialValue: item)
        _urls = State(initialValue: item.urls.joined(separator: "\n"))
        _tags = State(initialValue: item.tags.joined(separator: ", "))
        isNew = model.store.item(item.id) == nil
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    if isNew { Picker("Type", selection: $item.kind) { ForEach(Item.Kind.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) } } }
                    TextField("Nom", text: $item.title, prompt: Text("Exemple : GitHub"))
                }
                if item.kind != .note { credentials }
                if item.kind == .login || item.kind == .apiKey {
                    Section {
                        TextField("Sites", text: $urls, prompt: Text("https://exemple.com"), axis: .vertical).lineLimit(1...4)
                    } footer: {
                        Text(badURL.map { "« \($0) » n'est pas une adresse web." } ?? "Une adresse par ligne. L'extension ne remplit que ces sites et leurs sous-domaines.")
                            .foregroundStyle(badURL == nil ? Color.secondary : Theme.bad)
                    }
                }
                if item.kind == .login {
                    Section {
                        Toggle("Remplir dès l'ouverture du site", isOn: $item.autoFills)
                    } footer: {
                        Text("Sans clic, sur les adresses exactes ci-dessus et en https seulement. Évite cette option pour ta banque ou ta messagerie : un site piraté pourrait lire le mot de passe.")
                            .foregroundStyle(.secondary)
                    }
                }
                if item.kind == .server || item.kind == .database { machine }
                Section("Classement") {
                    Picker("Environnement", selection: $item.environment) { ForEach(Item.Environment.allCases) { Text($0.title).tag($0) } }
                    TextField("Étiquettes", text: $tags, prompt: Text("paiement, équipe"))
                    Toggle("Date d'expiration", isOn: Binding(get: { item.expiresAt != nil }, set: { item.expiresAt = $0 ? Date().addingTimeInterval(90 * 86_400) : nil }))
                    if let expiry = item.expiresAt { DatePicker("Expire le", selection: Binding(get: { expiry }, set: { item.expiresAt = $0 }), displayedComponents: .date) }
                }
                Section("Notes") { TextEditor(text: $item.notes).font(.body).frame(minHeight: item.kind == .note ? 160 : 60).accessibilityLabel("Notes") }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Spacer()
                Button("Annuler", role: .cancel) { model.draft = nil }.keyboardShortcut(.cancelAction)
                Button("Enregistrer", action: save).keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .disabled(item.title.trimmingCharacters(in: .whitespaces).isEmpty || badURL != nil || !hasValidCode)
            }.padding(14)
        }
        .frame(width: 520, height: 600)
        .tint(Theme.control)
    }

    private var credentials: some View {
        Section {
            TextField(item.kind.usernameLabel, text: $item.username)
            LabeledContent(item.kind.passwordLabel) {
                TextField(item.kind.passwordLabel, text: $item.password).font(.system(.body, design: .monospaced)).labelsHidden()
                Button { showsGenerator = true } label: { Image(systemName: "wand.and.stars") }.help("Générer").accessibilityLabel("Générer un mot de passe")
                    .popover(isPresented: $showsGenerator) { GeneratorView { item.password = $0; showsGenerator = false } }
            }
            if !item.password.isEmpty { StrengthBar(password: item.password).frame(maxWidth: .infinity, alignment: .trailing) }
            if item.kind == .login {
                TextField("Secret à usage unique", text: $item.totp, prompt: Text("Clé ou lien otpauth://"))
                if !hasValidCode { Text("Ce secret n'est pas valide. Copie la clé affichée sous le QR code du site.").foregroundStyle(Theme.bad) }
            }
        }
    }

    private var machine: some View {
        Section("Connexion") {
            if item.kind == .database {
                Picker("Moteur", selection: $item.engine) { ForEach(Item.engines, id: \.id) { Text($0.title).tag($0.id) } }
            }
            TextField("Hôte", text: $item.host, prompt: Text("10.0.0.1 ou db.exemple.com"))
            TextField("Port", text: $item.port, prompt: Text(item.kind == .server ? "22" : Item.engines.first { $0.id == item.engine }?.port ?? ""))
            if item.kind == .database { TextField("Base", text: $item.database) } else {
                LabeledContent("Clé privée") {
                    TextField("Clé privée", text: $item.privateKey, prompt: Text("-----BEGIN OPENSSH PRIVATE KEY-----"), axis: .vertical)
                        .lineLimit(1...4).font(.system(.callout, design: .monospaced)).labelsHidden()
                }
                HStack {
                    if !item.privateKey.isEmpty { keyStatus }
                    Spacer()
                    Button("Choisir un fichier…", action: chooseKey)
                    Button("Créer une clé") { item.privateKey = SSHKey.generate() }.disabled(!item.privateKey.isEmpty)
                }
            }
        }
    }

    @ViewBuilder private var keyStatus: some View {
        switch Result(catching: { try SSHKey(item.privateKey) }) {
        case .success(let key): Label(key.type, systemImage: "checkmark.circle").foregroundStyle(.secondary)
        case .failure(let error): Text(error.localizedDescription).foregroundStyle(Theme.bad).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func chooseKey() {
        let panel = NSOpenPanel()
        panel.showsHiddenFiles = true
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh")
        panel.message = "Choisis la clé privée, le fichier sans « .pub »."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let text = try String(contentsOf: url, encoding: .utf8)
            _ = try SSHKey(text)
            item.privateKey = text
        } catch {
            // L'éditeur couvre la fenêtre : l'alerte du modèle resterait cachée dessous.
            let alert = NSAlert()
            alert.messageText = "Clé non importée"
            alert.informativeText = error is VaultError ? error.localizedDescription : SSHKey.unreadable.message
            alert.runModal()
        }
    }

    private func split(_ text: String, _ separators: String) -> [String] {
        text.split { separators.contains($0) }.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
    private var badURL: String? { split(urls, "\n").first { SiteMatcher.host($0) == nil } }
    private var hasValidCode: Bool { item.totp.isEmpty || TOTP(item.totp) != nil }

    private func save() {
        item.urls = split(urls, "\n").map { $0.contains("://") ? $0 : "https://" + $0 }
        item.tags = split(tags, ",")
        item.host = item.host.trimmingCharacters(in: .whitespaces)
        item.port = item.port.trimmingCharacters(in: .whitespaces)
        model.save(item)
    }
}

struct GeneratorView: View {
    @ObservedObject private var preferences = Preferences.shared
    @State private var password = ""
    let use: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SecretText(text: password).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            Picker("Forme", selection: $preferences.rules.mode) { Text("Caractères").tag(PasswordRules.Mode.characters); Text("Mots").tag(PasswordRules.Mode.words) }
                .pickerStyle(.segmented).labelsHidden()
            if preferences.rules.mode == .characters {
                LabeledContent("\(preferences.rules.length) caractères") {
                    Slider(value: Binding(get: { Double(preferences.rules.length) }, set: { preferences.rules.length = Int($0) }), in: 8...64).frame(width: 160)
                }
                Toggle("Majuscules", isOn: $preferences.rules.uppercase)
                Toggle("Chiffres", isOn: $preferences.rules.digits)
                Toggle("Symboles", isOn: $preferences.rules.symbols)
                Toggle("Éviter les caractères semblables (l, 1, O, 0)", isOn: $preferences.rules.avoidsLookalikes)
            } else {
                Stepper("\(preferences.rules.words) mots", value: $preferences.rules.words, in: 4...12)
            }
            Text("Environ \(Int(preferences.rules.bits)) bits d'entropie").font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Un autre") { password = preferences.rules.generate() }
                Spacer()
                Button("Utiliser") { use(password) }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(16).frame(width: 330)
        .onAppear { password = preferences.rules.generate() }
        .onChange(of: preferences.rules) { password = preferences.rules.generate() }
    }
}
