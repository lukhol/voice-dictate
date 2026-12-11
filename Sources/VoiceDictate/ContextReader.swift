import AppKit
import ApplicationServices

struct DictationContext {
    var appName: String
    var bundleId: String
    var windowTitle: String?
    /// Text around the cursor in the focused field.
    var fieldText: String?
    var selectedText: String?
    var screenshotJPEG: Data?
}

/// Reads what the user is looking at through the Accessibility API.
/// Text is cheaper, faster and more exact than a screenshot.
enum ContextReader {
    private static let maxFieldChars = 3000

    static func isTrusted(prompt: Bool) -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    static func frontmostApp() -> NSRunningApplication? {
        NSWorkspace.shared.frontmostApplication
    }

    static func read(app: NSRunningApplication) -> DictationContext {
        var context = DictationContext(
            appName: app.localizedName ?? "Unknown",
            bundleId: app.bundleIdentifier ?? ""
        )
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        if let window: AXUIElement = attribute(appElement, kAXFocusedWindowAttribute) {
            context.windowTitle = attribute(window, kAXTitleAttribute)
        }
        if let focused: AXUIElement = attribute(appElement, kAXFocusedUIElementAttribute) {
            context.selectedText = nonEmpty(attribute(focused, kAXSelectedTextAttribute))
            context.fieldText = nonEmpty(attribute(focused, kAXValueAttribute)).map { textNearCursor($0, element: focused) }
        }
        return context
    }

    static func focusedFieldText() -> String? {
        let systemWide = AXUIElementCreateSystemWide()
        guard let focused: AXUIElement = attribute(systemWide, kAXFocusedUIElementAttribute) else { return nil }
        return attribute(focused, kAXValueAttribute)
    }

    /// Screen rectangle of the text cursor, in Accessibility coordinates. nil where the app doesn't expose it.
    static func caretRect(app: NSRunningApplication) -> CGRect? {
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        guard let focused: AXUIElement = attribute(appElement, kAXFocusedUIElementAttribute),
              let range: AXValue = attribute(focused, kAXSelectedTextRangeAttribute)
        else { return nil }
        var bounds: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(focused, kAXBoundsForRangeParameterizedAttribute as CFString,
                                                         range, &bounds) == .success,
              let value = bounds, CFGetTypeID(value) == AXValueGetTypeID()
        else { return nil }
        var rect = CGRect.zero
        guard AXValueGetValue(value as! AXValue, .cgRect, &rect), rect.height > 0 else { return nil }
        return rect
    }

    /// Long documents: keep the part right before the cursor, which is what the new text continues.
    private static func textNearCursor(_ text: String, element: AXUIElement) -> String {
        guard text.count > maxFieldChars else { return text }
        var cursor = text.count
        if let rangeValue: AXValue = attribute(element, kAXSelectedTextRangeAttribute) {
            var range = CFRange()
            if AXValueGetValue(rangeValue, .cfRange, &range) {
                cursor = min(max(range.location, 0), text.count)
            }
        }
        let end = text.index(text.startIndex, offsetBy: cursor)
        let start = text.index(end, offsetBy: -min(maxFieldChars, cursor))
        return String(text[start..<end])
    }

    private static func attribute<T>(_ element: AXUIElement, _ name: String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value as? T
    }

    private static func nonEmpty(_ text: String?) -> String? {
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return text
    }
}
