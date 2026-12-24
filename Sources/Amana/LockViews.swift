import LocalAuthentication
import SwiftUI
import AmanaCore

struct RootView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var store: VaultStore

    var body: some View {
        Group {
            if let code = model.recoveryCode {
                RecoveryCodeView(model: model, code: code)
            } else {
                switch store.state {
                case .missing: CreateView(model: model)
                case .locked: UnlockView(model: model, store: store)
                case .unlocked: if model.mustChangePassword { NewPasswordView(model: model) } else { MainView(model: model, store: store) }
                }
            }
        }
        .tint(Theme.control)
        .frame(minWidth: 860, minHeight: 540)
        .alert(Product.name, isPresented: Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } })) {
            Button("OK") {}
        } message: { Text(model.alert ?? "") }
    }
}

/// Cadre commun aux écrans d'entrée.
private struct GateLayout<Content: View>: View {
    let title: String
    let message: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 18) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 88, height: 88).accessibilityHidden(true)
            VStack(spacing: 6) {
                Text(title).font(.title2.weight(.semibold))
                Text(message).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            content
        }
        .frame(width: 380)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Deux champs de saisie, avec la solidité et une proposition de phrase.
private struct NewPasswordFields: View {
    @Binding var password: String
    @Binding var confirmation: String
    @State private var suggestion: String?
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SecureField("Mot de passe maître", text: $password).focused($isFocused)
            SecureField("Répète le mot de passe", text: $confirmation)
            HStack {
                StrengthBar(password: password)
                Spacer()
                Button("Proposer une phrase") {
                    var rules = PasswordRules(); rules.mode = .words
                    suggestion = rules.generate(); password = suggestion!; confirmation = ""
                }.buttonStyle(.link)
            }
            if let suggestion {
                Text(suggestion).font(.system(.callout, design: .monospaced)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                Text("Note cette phrase sur papier, puis tape-la dans le deuxième champ.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .textFieldStyle(.roundedBorder).controlSize(.large)
        .onAppear { isFocused = true }
    }
}

private struct ErrorText: View {
    let text: String?
    var body: some View {
        if let text { Label(text, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(Theme.bad).fixedSize(horizontal: false, vertical: true) }
    }
}

private struct GateButton: View {
    let title: String
    let isWorking: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            // Le texte reste en place pendant l'attente : le bouton garde sa taille.
            Text(title).opacity(isWorking ? 0 : 1).overlay { if isWorking { ProgressView().controlSize(.small) } }.frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction).disabled(isWorking)
    }
}

struct CreateView: View {
    @ObservedObject var model: AppModel
    @State private var password = ""
    @State private var confirmation = ""
    @State private var error: String?
    @State private var isWorking = false

    var body: some View {
        GateLayout(title: "Crée ton coffre", message: "Le mot de passe maître ouvre tout le reste. Il n'est enregistré nulle part.") {
            NewPasswordFields(password: $password, confirmation: $confirmation)
            ErrorText(text: error)
            GateButton(title: "Créer le coffre", isWorking: isWorking) {
                guard password == confirmation else { error = "Les deux mots de passe sont différents."; return }
                isWorking = true
                Task {
                    defer { isWorking = false }
                    do { model.recoveryCode = try await model.store.create(password: password) } catch { self.error = error.localizedDescription }
                }
            }
        }
    }
}

/// Après une entrée par code de secours.
struct NewPasswordView: View {
    @ObservedObject var model: AppModel
    @State private var password = ""
    @State private var confirmation = ""
    @State private var error: String?
    @State private var isWorking = false

    var body: some View {
        GateLayout(title: "Choisis un nouveau mot de passe maître", message: "L'ancien mot de passe et l'ancien code de secours ne marcheront plus.") {
            NewPasswordFields(password: $password, confirmation: $confirmation)
            ErrorText(text: error)
            GateButton(title: "Changer le mot de passe", isWorking: isWorking) {
                guard password == confirmation else { error = "Les deux mots de passe sont différents."; return }
                isWorking = true
                Task {
                    defer { isWorking = false }
                    do {
                        model.recoveryCode = try await model.store.changePassword(to: password)
                        model.mustChangePassword = false
                    } catch { self.error = error.localizedDescription }
                }
            }
        }
    }
}

struct RecoveryCodeView: View {
    @ObservedObject var model: AppModel
    let code: String
    @State private var isNoted = false

    var body: some View {
        GateLayout(title: "Note ton code de secours", message: "Ce code ouvre le coffre si tu oublies le mot de passe maître. Il ne s'affichera plus.") {
            Text(code).font(.system(size: 17, weight: .medium, design: .monospaced)).multilineTextAlignment(.center).textSelection(.enabled)
                .padding(16).frame(maxWidth: .infinity).background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
            HStack {
                CopyButton(title: "Copier", label: "Copier le code de secours") { model.copy(code) }
                Button("Enregistrer dans un fichier…") { model.saveRecoveryCode(code) }
            }
            Toggle("J'ai rangé ce code hors de ce Mac", isOn: $isNoted)
            Button { model.recoveryCode = nil } label: { Text("Ouvrir le coffre").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent).controlSize(.large).disabled(!isNoted)
        }
    }
}

struct UnlockView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var store: VaultStore
    @State private var password = ""
    @State private var error: String?
    @State private var isWorking = false
    @State private var usesRecovery = false
    @FocusState private var isFocused: Bool

    var body: some View {
        GateLayout(title: usesRecovery ? "Entre ton code de secours" : "Coffre verrouillé",
                   message: usesRecovery ? "Tu choisiras ensuite un nouveau mot de passe maître." : "Entre ton mot de passe maître.") {
            Group {
                if usesRecovery { TextField("XXXX-XXXX-…", text: $password).font(.system(.body, design: .monospaced)) } else { SecureField("Mot de passe maître", text: $password) }
            }
            .textFieldStyle(.roundedBorder).controlSize(.large).focused($isFocused).onSubmit(unlock)
            ErrorText(text: error)
            GateButton(title: "Déverrouiller", isWorking: isWorking, action: unlock)
            HStack {
                if store.hasTouchID, VaultCrypto.hasTouchID, !usesRecovery {
                    Button { useTouchID() } label: { Label("Touch ID", systemImage: "touchid") }
                }
                Button(usesRecovery ? "Utiliser le mot de passe" : "Mot de passe oublié") { usesRecovery.toggle(); password = ""; error = nil; isFocused = true }
            }.buttonStyle(.link)
        }
        .onAppear {
            isFocused = true
            if store.hasTouchID, VaultCrypto.hasTouchID, NSApp.isActive { useTouchID() }
        }
    }

    private func unlock() {
        guard !password.isEmpty, !isWorking else { return }
        isWorking = true; error = nil
        Task {
            defer { isWorking = false; password = "" }
            do {
                if usesRecovery { try store.unlock(recoveryCode: password); model.mustChangePassword = true } else { try await store.unlock(password: password) }
            } catch { self.error = error.localizedDescription; isFocused = true }
        }
    }

    private func useTouchID() {
        guard !isWorking else { return }
        isWorking = true; error = nil
        let context = LAContext()
        context.localizedReason = "ouvrir ton coffre"
        Task {
            defer { isWorking = false }
            do { try await store.unlockWithTouchID(context) } catch {
                // Un doigt retiré ou un « Annuler » n'est pas une erreur : le champ du mot de passe reste là.
                if (error as? LAError)?.code != .userCancel { self.error = "Touch ID n'a pas ouvert le coffre. Entre ton mot de passe maître." }
                isFocused = true
            }
        }
    }
}
