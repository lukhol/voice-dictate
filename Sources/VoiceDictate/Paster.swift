import AppKit
import Carbon.HIToolbox

/// Types text into the focused field via the clipboard and a synthetic Cmd+V,
/// then puts the user's previous clipboard back.
enum Paster {
    private static let modifierKeys: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate, .maskShift]
    private static let maxModifierWait: TimeInterval = 2

    /// Waits until no modifier key is held: right after a ⌃⌥⌘ shortcut the synthetic Cmd+V
    /// would otherwise arrive as ⌃⌥⌘V and paste nothing.
    static func paste(_ text: String) {
        let started = Date()
        func pasteWhenModifiersUp() {
            let held = !CGEventSource.flagsState(.combinedSessionState).intersection(modifierKeys).isEmpty
            if held && Date().timeIntervalSince(started) < maxModifierWait {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { pasteWhenModifiersUp() }
            } else {
                let waited = Date().timeIntervalSince(started)
                if waited > 0.01 { Log.info(String(format: "waited %.2fs for modifier keys to be released", waited)) }
                pasteNow(text)
            }
        }
        pasteWhenModifiersUp()
    }

    private static func pasteNow(_ text: String) {
        let pasteboard = NSPasteboard.general
        let saved = pasteboard.pasteboardItems?.map(copy) ?? []

        let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "unknown app"
        let fieldBefore = ContextReader.focusedFieldText()

        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        sendCommandV()
        logResult(app: app, fieldBefore: fieldBefore)

        // The target app reads the clipboard asynchronously; restoring too early pastes the old content.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            pasteboard.clearContents()
            if !saved.isEmpty { pasteboard.writeObjects(saved) }
        }
    }

    private static func copy(_ item: NSPasteboardItem) -> NSPasteboardItem {
        let clone = NSPasteboardItem()
        for type in item.types {
            if let data = item.data(forType: type) { clone.setData(data, forType: type) }
        }
        return clone
    }

    /// A real ⌘ press around V, with short gaps: some apps (Electron ones especially) drop a bare V
    /// that only carries the Command flag, or events that arrive all at once.
    private static func sendCommandV() {
        let source = CGEventSource(stateID: .hidSystemState)
        let command = CGKeyCode(kVK_Command)
        let keyV = CGKeyCode(kVK_ANSI_V)
        let steps: [(key: CGKeyCode, down: Bool)] = [(command, true), (keyV, true), (keyV, false), (command, false)]
        for step in steps {
            let event = CGEvent(keyboardEventSource: source, virtualKey: step.key, keyDown: step.down)
            event?.flags = step.key == command && !step.down ? [] : .maskCommand
            event?.post(tap: .cghidEventTap)
            usleep(10_000)
        }
    }

    /// Apps that expose the field text through Accessibility show whether the paste landed.
    private static func logResult(app: String, fieldBefore: String?) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            let fieldAfter = ContextReader.focusedFieldText()
            let result = if fieldBefore == nil && fieldAfter == nil { "field not readable" }
                else if fieldBefore != fieldAfter { "field changed" }
                else { "FIELD UNCHANGED, paste lost" }
            Log.info("paste into \(app): \(result)")
        }
    }
}
