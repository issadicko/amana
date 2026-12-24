import AppKit
import SwiftUI
import AmanaCore

extension NSColor {
    static func adaptive(light: UInt32, dark: UInt32) -> NSColor {
        func color(_ hex: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
        }
        return NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? color(dark) : color(light) }
    }
}

enum Theme {
    /// Vert jade. Fond des sélections, toujours avec du texte `onAccent`.
    static let accent = Color(nsColor: .adaptive(light: 0x2FBF8F, dark: 0x2FBF8F))
    static let onAccent = Color(nsColor: .adaptive(light: 0x00251A, dark: 0x00251A))
    /// Même teinte, lisible comme texte ou icône sur le fond de la fenêtre.
    static let accentText = Color(nsColor: .adaptive(light: 0x0A6B4C, dark: 0x55D6AB))
    /// Fond des contrôles que macOS dessine avec un texte blanc.
    static let control = Color(nsColor: .adaptive(light: 0x0A6B4C, dark: 0x0F7D59))
    static let good = Color(nsColor: .adaptive(light: 0x1B7F46, dark: 0x5CD18B))
    static let warning = Color(nsColor: .adaptive(light: 0x8F5A00, dark: 0xF6B43C))
    static let bad = Color(nsColor: .adaptive(light: 0xBE2F26, dark: 0xFF7F73))
}

extension Item.Environment {
    var color: Color {
        switch self {
        case .none: .secondary
        case .production: Theme.bad
        case .staging: Theme.warning
        case .development: Theme.accentText
        }
    }
}

extension Issue {
    var color: Color { isSerious ? Theme.bad : Theme.warning }
    var symbol: String { isSerious ? "exclamationmark.triangle.fill" : "clock" }
}

extension Strength.Level {
    var color: Color { self == .weak ? Theme.bad : self == .fair ? Theme.warning : Theme.good }
}

struct EnvironmentBadge: View {
    let environment: Item.Environment
    /// Vaut `.increased` sur une ligne sélectionnée : le fond coloré rendrait le badge illisible.
    @SwiftUI.Environment(\.backgroundProminence) private var prominence
    var body: some View {
        let color = prominence == .increased ? Color.white : environment.color
        if environment != .none {
            Text(environment.title).font(.caption.weight(.medium)).foregroundStyle(color)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(color.opacity(prominence == .increased ? 0.22 : 0.13), in: RoundedRectangle(cornerRadius: 5))
        }
    }
}

struct IssueIcon: View {
    let issues: [Issue]
    @SwiftUI.Environment(\.backgroundProminence) private var prominence
    var body: some View {
        if let issue = issues.first {
            Image(systemName: issue.symbol).foregroundStyle(prominence == .increased ? .white : issue.color)
                .help(issues.map(\.title).joined(separator: "\n")).accessibilityLabel(issue.title)
        }
    }
}

/// Jauge de solidité. Le mot accompagne la couleur, pour qui ne distingue pas le rouge du vert.
struct StrengthBar: View {
    let password: String
    var body: some View {
        let level = Strength.level(password)
        HStack(spacing: 8) {
            ProgressView(value: min(Strength.bits(password), 100), total: 100).tint(level.color).frame(width: 120)
            Text(password.isEmpty ? " " : level.title).font(.caption).foregroundStyle(level.color)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Solidité : \(level.title)")
    }
}

/// Bouton qui confirme la copie en changeant d'icône pendant 1,2 s.
struct CopyButton: View {
    var title: String?
    let label: String
    let action: () -> Void
    @State private var done = false

    var body: some View {
        Button {
            action()
            done = true
            Task { try? await Task.sleep(for: .seconds(1.2)); done = false }
        } label: {
            if let title {
                Label(done ? "Copié" : title, systemImage: done ? "checkmark" : "doc.on.doc")
            } else {
                Image(systemName: done ? "checkmark" : "doc.on.doc").frame(width: 16)
            }
        }
        .help(label)
        .accessibilityLabel(label)
    }
}

/// Mot de passe en police fixe. Chiffres et symboles ont une couleur, pour ne pas confondre O et 0.
struct SecretText: View {
    let text: String
    var body: some View {
        text.reduce(Text("")) { result, character in
            result + Text(String(character)).foregroundColor(character.isNumber ? Theme.accentText : character.isLetter ? .primary : Theme.warning)
        }
        .font(.system(.body, design: .monospaced))
        .textSelection(.enabled)
    }
}

struct KeyCap: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: 10.5, weight: .medium, design: .rounded))
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
    }
}

/// Message bref en bas de l'écran.
@MainActor
final class Toast {
    static let shared = Toast()
    private var panel: NSPanel?
    private var task: Task<Void, Never>?

    func show(_ text: String) {
        task?.cancel()
        panel?.orderOut(nil)
        let view = NSHostingView(rootView: Label(text, systemImage: "checkmark.circle.fill").font(.system(size: 14, weight: .medium))
            .padding(.horizontal, 18).padding(.vertical, 11).background(.regularMaterial, in: Capsule()).padding(12))
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: view.fittingSize), styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.contentView = view
        if let frame = NSScreen.main?.visibleFrame { panel.setFrameOrigin(NSPoint(x: frame.midX - view.fittingSize.width / 2, y: frame.minY + 90)) }
        panel.orderFrontRegardless()
        self.panel = panel
        task = Task { try? await Task.sleep(for: .seconds(1.6)); if !Task.isCancelled { panel.orderOut(nil) } }
    }
}
