import AppKit
import Carbon.HIToolbox

/// Types text into the focused field via the clipboard and a synthetic Cmd+V,
/// then puts the user's previous clipboard back.
enum Paster {
    static func paste(_ text: String) {
        let pasteboard = NSPasteboard.general
        let saved = pasteboard.pasteboardItems?.map(copy) ?? []

        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        sendCommandV()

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

    private static func sendCommandV() {
        let source = CGEventSource(stateID: .combinedSessionState)
        let keyV = CGKeyCode(kVK_ANSI_V)
        let down = CGEvent(keyboardEventSource: source, virtualKey: keyV, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: keyV, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }
}
