import SwiftUI
import AmanaCore

struct MainView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var store: VaultStore

    var body: some View {
        NavigationSplitView {
            sidebar.navigationSplitViewColumnWidth(min: 180, ideal: 205, max: 260)
        } content: {
            Group {
                switch model.section {
                case .log: LogView(store: store)
                case .generated: GeneratedView(model: model, store: store)
                default: list
                }
            }
                .navigationSplitViewColumnWidth(min: 260, ideal: 310, max: 420)
        } detail: {
            if model.section != .log, model.section != .generated, let item = model.selection.flatMap(store.item) {
                ItemDetail(model: model, item: item).id(item.id)
            } else {
                ContentUnavailableView {
                    Label(store.items.isEmpty ? "Ton coffre est vide" : "Aucun accès choisi", systemImage: "key.horizontal")
                } description: {
                    Text(store.items.isEmpty ? "Ajoute un accès ou importe l'export CSV de ton navigateur." : "Choisis un accès dans la liste.")
                } actions: {
                    if store.items.isEmpty {
                        Button("Nouvel accès") { model.newItem() }.buttonStyle(.borderedProminent)
                        Button("Importer un CSV…") { model.importCSV() }
                    }
                }
            }
        }
        .sheet(item: $model.draft) { ItemEditor(model: model, item: $0) }
    }

    private var sidebar: some View {
        List(selection: $model.section) {
            Label("Tous les accès", systemImage: "square.stack").tag(AppModel.Section.all)
            Label("Favoris", systemImage: "star").tag(AppModel.Section.favorites)
            Label("À corriger", systemImage: "exclamationmark.triangle").badge(model.issues.count).tag(AppModel.Section.issues)
            Section("Types") {
                ForEach(Item.Kind.allCases) { kind in Label(kind.plural, systemImage: kind.symbol).tag(AppModel.Section.kind(kind)) }
            }
            let environments = Item.Environment.allCases.filter { value in value != .none && store.items.contains { $0.environment == value } }
            if !environments.isEmpty {
                Section("Environnements") {
                    ForEach(environments) { value in
                        Label { Text(value.title) } icon: { Image(systemName: "circle.fill").font(.system(size: 9)).foregroundStyle(value.color) }
                            .tag(AppModel.Section.environment(value))
                    }
                }
            }
            let tags = Set(store.items.flatMap(\.tags)).sorted()
            if !tags.isEmpty { Section("Étiquettes") { ForEach(tags, id: \.self) { Label($0, systemImage: "tag").tag(AppModel.Section.tag($0)) } } }
            Section("Suivi") {
                Label("Générés", systemImage: "wand.and.stars").badge(store.data.generated.count).tag(AppModel.Section.generated)
                Label("Journal", systemImage: "list.bullet.rectangle").tag(AppModel.Section.log)
                Label("Corbeille", systemImage: "trash").tag(AppModel.Section.trash)
            }
        }
        .tint(Theme.accentText)
        .safeAreaInset(edge: .bottom) {
            Button { store.lock() } label: { Label("Verrouiller", systemImage: "lock").frame(maxWidth: .infinity, alignment: .leading) }
                .buttonStyle(.borderless).foregroundStyle(Theme.accentText).padding(12)
        }
    }

    private var list: some View {
        let items = model.items(in: model.section)
        return List(items, selection: $model.selection) { item in
            ItemRow(item: item, issues: model.issues[item.id] ?? [])
                .contextMenu {
                    if !item.password.isEmpty { Button("Copier \(item.kind.passwordLabel.lowercased())") { model.copyPassword(item) } }
                    if !item.username.isEmpty { Button("Copier l'identifiant") { model.copy(item.username, isSecret: false) } }
                    if item.deletedAt == nil {
                        Button("Modifier…") { model.draft = item }
                        Divider()
                        Button("Mettre à la corbeille", role: .destructive) { model.attempt { try store.moveToTrash(item.id) } }
                    }
                }
        }
        .overlay {
            if items.isEmpty {
                if !model.query.isEmpty { ContentUnavailableView.search(text: model.query) } else {
                    ContentUnavailableView(emptyTitle, systemImage: model.section == .issues ? "checkmark.shield" : "tray")
                }
            }
        }
        .searchable(text: $model.query, placement: .toolbar, prompt: "Chercher un accès")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { model.newItem() } label: { Label("Nouvel accès", systemImage: "plus") }.help("Nouvel accès (⌘N)")
            }
        }
    }

    private var emptyTitle: String {
        switch model.section {
        case .issues: "Rien à corriger"
        case .trash: "La corbeille est vide"
        case .favorites: "Aucun favori"
        default: "Aucun accès ici"
        }
    }
}

struct ItemRow: View {
    let item: Item
    let issues: [Issue]

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: item.kind.symbol).frame(width: 22).foregroundStyle(.secondary).accessibilityLabel(item.kind.title)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title.isEmpty ? "Sans nom" : item.title).lineLimit(1)
                Text(item.subtitle).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            IssueIcon(issues: issues)
            EnvironmentBadge(environment: item.environment)
        }
        .padding(.vertical, 3)
    }
}

struct LogView: View {
    @ObservedObject var store: VaultStore
    var body: some View {
        List(store.data.log.reversed()) { entry in
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(entry.title).lineLimit(1)
                    Spacer()
                    Text(entry.date, format: .dateTime.day().month().hour().minute()).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
                Text("\(entry.action.title) · \(entry.source)").font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(.vertical, 3)
        }
        .overlay { if store.data.log.isEmpty { ContentUnavailableView("Le journal est vide", systemImage: "list.bullet.rectangle") } }
        .navigationTitle("Journal")
    }
}

/// Mots de passe générés dans une page et jamais enregistrés dans un accès.
struct GeneratedView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var store: VaultStore
    var body: some View {
        List(store.data.generated.reversed()) { entry in
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(SiteMatcher.host(entry.origin) ?? entry.origin).lineLimit(1)
                    Spacer()
                    Text(entry.date, format: .dateTime.day().month().hour().minute()).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
                HStack {
                    SecretText(text: entry.password).lineLimit(1)
                    Spacer()
                    CopyButton(label: "Copier ce mot de passe") { model.copy(entry.password) }
                    Button {
                        var item = Item(title: SiteMatcher.host(entry.origin) ?? "", password: entry.password, urls: [entry.origin])
                        item.createdAt = entry.date
                        model.draft = item
                    } label: { Image(systemName: "plus.circle") }.help("Créer un accès").accessibilityLabel("Créer un accès")
                    Button { model.attempt { try store.update { $0.generated.removeAll { $0.id == entry.id } } } } label: { Image(systemName: "trash") }
                        .help("Supprimer").accessibilityLabel("Supprimer")
                }.buttonStyle(.borderless).tint(Theme.accentText)
            }
            .padding(.vertical, 3)
        }
        .overlay {
            if store.data.generated.isEmpty {
                ContentUnavailableView("Rien à récupérer", systemImage: "wand.and.stars", description: Text("Un mot de passe généré dans une page reste ici tant que tu ne l'enregistres pas."))
            }
        }
        .navigationTitle("Générés")
    }
}

struct ItemDetail: View {
    @ObservedObject var model: AppModel
    let item: Item
    @State private var isRevealed = false
    @State private var showsHistory = false
    @State private var confirmsDeletion = false

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    Image(systemName: item.kind.symbol).font(.title2).foregroundStyle(Theme.accentText).frame(width: 40, height: 40)
                        .background(Theme.accent.opacity(0.15), in: RoundedRectangle(cornerRadius: 9)).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.title.isEmpty ? "Sans nom" : item.title).font(.title2.weight(.semibold)).textSelection(.enabled)
                        HStack(spacing: 6) {
                            Text(item.kind.title).foregroundStyle(.secondary)
                            EnvironmentBadge(environment: item.environment)
                            ForEach(item.tags, id: \.self) { Text("#\($0)").foregroundStyle(.secondary) }
                        }
                    }
                }
                .padding(.vertical, 4)
                ForEach(model.issues[item.id] ?? [], id: \.self) { issue in Label(issue.title, systemImage: issue.symbol).foregroundStyle(issue.color) }
            }
            Section {
                if !item.username.isEmpty { field(item.kind.usernameLabel, item.username) }
                if !item.password.isEmpty { password }
                if let totp = TOTP(item.totp) { code(totp) }
                ForEach(item.urls, id: \.self) { url in
                    LabeledContent("Site") {
                        if let link = URL(string: url), ["http", "https"].contains(link.scheme) { Link(url, destination: link).foregroundStyle(Theme.accentText) } else { Text(url) }
                    }
                }
                if item.autoFills { LabeledContent("Remplissage") { Label("Dès l'ouverture du site", systemImage: "bolt.fill") } }
                if !item.host.isEmpty { field("Serveur", item.host + (item.port.isEmpty ? "" : ":\(item.port)")) }
                if !item.database.isEmpty { field("Base", item.database) }
                if let connection = item.connection { field("Connexion", connection, monospaced: true) }
                if !item.privateKey.isEmpty {
                    LabeledContent("Clé privée") {
                        CopyButton(title: "Copier", label: "Copier la clé privée") { model.copy(item.privateKey); model.attempt { try model.store.recordUse(item.id, .copied) } }
                    }
                    if let key = try? SSHKey(item.privateKey) {
                        LabeledContent("Clé publique") {
                            CopyButton(title: "Copier", label: "Copier la clé publique") { model.copy(key.publicLine(comment: item.title), isSecret: false) }
                        }
                        LabeledContent("Empreinte") { Text(key.fingerprint).font(.system(.callout, design: .monospaced)).textSelection(.enabled).lineLimit(1).truncationMode(.middle) }
                    }
                }
                if let expiry = item.expiresAt { LabeledContent("Expire le") { Text(expiry, format: .dateTime.day().month(.wide).year()) } }
            }
            let duplicates = SiteMatcher.duplicates(of: item, in: model.store.items)
            if !duplicates.isEmpty {
                Section {
                    LabeledContent {
                        Button("Regrouper") { model.attempt { try model.store.merge(duplicates, into: item) } }
                    } label: {
                        Text("Même compte dans \(duplicates.count) autre\(duplicates.count > 1 ? "s" : "") accès")
                        Text(duplicates.map(\.title).joined(separator: ", ")).lineLimit(2)
                    }
                } footer: { Text("Amana réunit les sites ici et met les autres accès à la corbeille.").foregroundStyle(.secondary) }
            }
            if !item.notes.isEmpty { Section("Notes") { Text(item.notes).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) } }
            if !item.history.isEmpty {
                Section {
                    DisclosureGroup("Anciens mots de passe (\(item.history.count))", isExpanded: $showsHistory) {
                        ForEach(item.history, id: \.self) { old in
                            LabeledContent { HStack { SecretText(text: old.password); CopyButton(label: "Copier cet ancien mot de passe") { model.copy(old.password) }.buttonStyle(.borderless) } } label: {
                                Text("Jusqu'au \(old.replacedAt, format: .dateTime.day().month().year())")
                            }
                        }
                    }
                }
            }
            Section {
                LabeledContent("Mot de passe changé le") { Text(item.passwordChangedAt, format: .dateTime.day().month(.wide).year()) }
                if let used = item.lastUsedAt { LabeledContent("Dernière utilisation") { Text(used, format: .dateTime.day().month(.wide).hour().minute()) } }
            }.foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
        // Les icônes sans fond prennent cette teinte, plus claire en thème sombre.
        .tint(Theme.accentText)
        .toolbar {
            if item.deletedAt == nil {
                Button { model.attempt { try model.store.toggleFavorite(item.id) } } label: {
                    Label(item.isFavorite ? "Retirer des favoris" : "Ajouter aux favoris", systemImage: item.isFavorite ? "star.fill" : "star")
                }.help(item.isFavorite ? "Retirer des favoris" : "Ajouter aux favoris")
                Button { model.draft = item } label: { Label("Modifier", systemImage: "pencil") }.help("Modifier (⌘E)").keyboardShortcut("e")
                Button { model.attempt { try model.store.moveToTrash(item.id); model.selection = nil } } label: { Label("Mettre à la corbeille", systemImage: "trash") }.help("Mettre à la corbeille")
            } else {
                Button("Restaurer") { model.attempt { try model.store.restore(item.id) } }
                Button("Supprimer définitivement", role: .destructive) { confirmsDeletion = true }
            }
        }
        .confirmationDialog("Supprimer « \(item.title) » définitivement ?", isPresented: $confirmsDeletion) {
            Button("Supprimer", role: .destructive) { model.attempt { try model.store.deleteForever(item.id) } }
        } message: { Text("Tu ne pourras plus le restaurer depuis la corbeille.") }
    }

    private func field(_ label: String, _ value: String, monospaced: Bool = false) -> some View {
        LabeledContent(label) {
            HStack {
                Text(value).font(monospaced ? .system(.body, design: .monospaced) : .body).textSelection(.enabled)
                CopyButton(label: "Copier : \(label)") { model.copy(value, isSecret: false) }.buttonStyle(.borderless)
            }
        }
    }

    private var password: some View {
        LabeledContent(item.kind.passwordLabel) {
            HStack {
                if isRevealed { SecretText(text: item.password) } else { Text("••••••••••••").foregroundStyle(.secondary).accessibilityLabel("Masqué") }
                Button {
                    isRevealed.toggle()
                    if isRevealed { model.attempt { try model.store.recordUse(item.id, .revealed) } }
                } label: { Image(systemName: isRevealed ? "eye.slash" : "eye").frame(width: 18) }
                    .help(isRevealed ? "Masquer" : "Afficher").accessibilityLabel(isRevealed ? "Masquer" : "Afficher")
                CopyButton(label: "Copier : \(item.kind.passwordLabel)") { model.copyPassword(item) }
            }.buttonStyle(.borderless)
        }
    }

    private func code(_ totp: TOTP) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            LabeledContent("Code à usage unique") {
                HStack {
                    let code = totp.code(at: context.date), half = code.count / 2
                    Text(code.prefix(half) + " " + code.dropFirst(half)).font(.system(.title3, design: .monospaced).weight(.medium))
                    Text("\(totp.remaining(at: context.date)) s").monospacedDigit().foregroundStyle(totp.remaining(at: context.date) <= 5 ? Theme.bad : .secondary)
                        .frame(width: 34, alignment: .trailing)
                    CopyButton(label: "Copier le code") { model.copy(totp.code()) }.buttonStyle(.borderless)
                }
            }
        }
    }
}
