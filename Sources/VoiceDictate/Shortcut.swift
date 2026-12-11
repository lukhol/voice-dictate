import Carbon.HIToolbox

/// A key with modifiers, written like "⌃⌥⌘D", "⇧F5" or "F18".
struct Shortcut {
    let keyCode: UInt32
    let modifiers: UInt32

    private static let modifierSymbols: [Character: Int] = ["⌃": controlKey, "⌥": optionKey, "⌘": cmdKey, "⇧": shiftKey]

    private static let keys: [String: Int] = [
        "A": kVK_ANSI_A, "B": kVK_ANSI_B, "C": kVK_ANSI_C, "D": kVK_ANSI_D, "E": kVK_ANSI_E, "F": kVK_ANSI_F,
        "G": kVK_ANSI_G, "H": kVK_ANSI_H, "I": kVK_ANSI_I, "J": kVK_ANSI_J, "K": kVK_ANSI_K, "L": kVK_ANSI_L,
        "M": kVK_ANSI_M, "N": kVK_ANSI_N, "O": kVK_ANSI_O, "P": kVK_ANSI_P, "Q": kVK_ANSI_Q, "R": kVK_ANSI_R,
        "S": kVK_ANSI_S, "T": kVK_ANSI_T, "U": kVK_ANSI_U, "V": kVK_ANSI_V, "W": kVK_ANSI_W, "X": kVK_ANSI_X,
        "Y": kVK_ANSI_Y, "Z": kVK_ANSI_Z,
        "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3, "4": kVK_ANSI_4,
        "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8, "9": kVK_ANSI_9,
        "F1": kVK_F1, "F2": kVK_F2, "F3": kVK_F3, "F4": kVK_F4, "F5": kVK_F5, "F6": kVK_F6, "F7": kVK_F7,
        "F8": kVK_F8, "F9": kVK_F9, "F10": kVK_F10, "F11": kVK_F11, "F12": kVK_F12, "F13": kVK_F13,
        "F14": kVK_F14, "F15": kVK_F15, "F16": kVK_F16, "F17": kVK_F17, "F18": kVK_F18, "F19": kVK_F19,
        "F20": kVK_F20, "SPACE": kVK_Space,
    ]

    init?(_ text: String) {
        var modifiers = 0
        var key = ""
        for character in text {
            if let flag = Self.modifierSymbols[character] { modifiers |= flag } else { key.append(character) }
        }
        guard let keyCode = Self.keys[key.trimmingCharacters(in: .whitespaces).uppercased()] else { return nil }
        self.keyCode = UInt32(keyCode)
        self.modifiers = UInt32(modifiers)
    }
}

/// System-wide shortcut through Carbon hot keys: this app takes the key press, so it never reaches the focused app,
/// and no Accessibility permission is needed. Reports both press and release.
final class ShortcutMonitor {
    private static let signature: OSType = "VDCT".utf8.reduce(0) { $0 << 8 | OSType($1) }

    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let onPress: () -> Void
    private let onRelease: () -> Void

    init(onPress: @escaping () -> Void, onRelease: @escaping () -> Void) {
        self.onPress = onPress
        self.onRelease = onRelease
    }

    /// false when another app already has this shortcut.
    func register(_ shortcut: Shortcut) -> Bool {
        unregister()
        installHandler()
        let id = EventHotKeyID(signature: Self.signature, id: 1)
        return RegisterEventHotKey(shortcut.keyCode, shortcut.modifiers, id, GetApplicationEventTarget(), 0, &hotKey) == noErr
    }

    func unregister() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
    }

    private func installHandler() {
        guard handler == nil else { return }
        var events = [kEventHotKeyPressed, kEventHotKeyReleased]
            .map { EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0)) }
        InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }
            let monitor = Unmanaged<ShortcutMonitor>.fromOpaque(userData).takeUnretainedValue()
            if GetEventKind(event) == UInt32(kEventHotKeyPressed) { monitor.onPress() } else { monitor.onRelease() }
            return noErr
        }, events.count, &events, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }
}
