import AppKit
import Carbon.HIToolbox

/// Un raccourci clavier global.
struct KeyCombo: Codable, Equatable {
    var keyCode: UInt32
    /// Masque au format Carbon, celui qu'attend `RegisterEventHotKey`.
    var modifiers: UInt32

    static let search = KeyCombo(keyCode: UInt32(kVK_ANSI_P), modifiers: UInt32(controlKey | optionKey))

    init(keyCode: UInt32, modifiers: UInt32) { self.keyCode = keyCode; self.modifiers = modifiers }

    /// `nil` sans ⌘, ⌃ ou ⌥ : le raccourci volerait une touche de frappe normale.
    init?(event: NSEvent) {
        var mask = 0
        if event.modifierFlags.contains(.command) { mask |= cmdKey }
        if event.modifierFlags.contains(.control) { mask |= controlKey }
        if event.modifierFlags.contains(.option) { mask |= optionKey }
        guard mask != 0 else { return nil }
        if event.modifierFlags.contains(.shift) { mask |= shiftKey }
        self.init(keyCode: UInt32(event.keyCode), modifiers: UInt32(mask))
    }

    var label: String {
        var text = ""
        for (flag, symbol) in [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")] where modifiers & UInt32(flag) != 0 {
            text += symbol
        }
        return text + keyName
    }

    private var keyName: String {
        let special: [Int: String] = [kVK_Space: "Espace", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_LeftArrow: "←", kVK_RightArrow: "→",
                                      kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5",
                                      kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12"]
        if let name = special[Int(keyCode)] { return name }
        // Demande la lettre au clavier actif : la touche « A » d'un QWERTY est « Q » en AZERTY.
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "?" }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        var deadKeys: UInt32 = 0, length = 0, characters = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes { buffer in
            UCKeyTranslate(buffer.bindMemory(to: UCKeyboardLayout.self).baseAddress!, UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0,
                           UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeys, 4, &length, &characters)
        }
        return status == noErr ? String(utf16CodeUnits: characters, count: length).uppercased() : "?"
    }
}

/// Enregistre des raccourcis globaux avec Carbon. Cette API ne demande aucune autorisation, contrairement à `CGEventTap`.
@MainActor
final class HotKeyCenter {
    static let shared = HotKeyCenter()
    private var actions: [UInt32: () -> Void] = [:]
    private var references: [UInt32: EventHotKeyRef] = [:]
    private var isInstalled = false

    /// Renvoie `false` si une autre app possède déjà ce raccourci.
    @discardableResult
    func register(id: UInt32, combo: KeyCombo?, action: @escaping () -> Void) -> Bool {
        installHandler()
        if let old = references.removeValue(forKey: id) { UnregisterEventHotKey(old) }
        actions[id] = action
        guard let combo else { return true }
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(combo.keyCode, combo.modifiers, EventHotKeyID(signature: 0x414D_414E, id: id),
                                         GetApplicationEventTarget(), 0, &reference)
        references[id] = reference
        return status == noErr
    }

    private func installHandler() {
        guard !isInstalled else { return }
        isInstalled = true
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            let number = id.id
            MainActor.assumeIsolated { HotKeyCenter.shared.actions[number]?() }
            return noErr
        }, 1, &type, nil, nil)
    }
}
