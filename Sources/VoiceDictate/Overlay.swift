import AppKit

/// Floating live preview near the text cursor. Never takes focus, so the target app keeps the cursor.
final class Overlay {
    private static let maxWidth: CGFloat = 520
    private static let padding: CGFloat = 12

    private let panel: NSPanel
    private let label = NSTextField(wrappingLabelWithString: "")
    private let background = NSVisualEffectView()
    private var anchor: CGRect?

    init() {
        panel = NSPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]

        background.material = .hudWindow
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 10
        background.layer?.masksToBounds = true
        panel.contentView = background

        label.font = .systemFont(ofSize: 14)
        label.textColor = .labelColor
        label.maximumNumberOfLines = 6
        label.lineBreakMode = .byTruncatingHead
        background.addSubview(label)
    }

    /// `caret` is in Accessibility coordinates (origin at the top left of the primary screen); nil when unknown.
    func show(caret: CGRect?) {
        anchor = caret
        update("Listening…", secondary: true)
        panel.orderFrontRegardless()
    }

    func update(_ text: String, secondary: Bool = false) {
        label.stringValue = text
        label.textColor = secondary ? .secondaryLabelColor : .labelColor
        layout()
    }

    func hide() {
        panel.orderOut(nil)
    }

    private func layout() {
        let width = Self.maxWidth - 2 * Self.padding
        label.preferredMaxLayoutWidth = width
        let size = label.sizeThatFits(NSSize(width: width, height: .greatestFiniteMagnitude))
        let labelSize = NSSize(width: min(width, max(size.width, 120)), height: size.height)
        let frameSize = NSSize(width: labelSize.width + 2 * Self.padding, height: labelSize.height + 2 * Self.padding)
        label.frame = NSRect(origin: NSPoint(x: Self.padding, y: Self.padding), size: labelSize)
        panel.setFrame(NSRect(origin: origin(for: frameSize), size: frameSize), display: true)
    }

    private func origin(for size: NSSize) -> NSPoint {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        if let caret = anchor, caret.width >= 0, caret.height > 0 {
            let caretBottom = primaryHeight - caret.maxY
            let screen = NSScreen.screens.first { $0.frame.contains(NSPoint(x: caret.minX, y: caretBottom)) } ?? NSScreen.main
            let visible = screen?.visibleFrame ?? .zero
            var y = caretBottom - size.height - 6
            if y < visible.minY { y = primaryHeight - caret.minY + 6 }
            let x = min(max(caret.minX, visible.minX + 8), visible.maxX - size.width - 8)
            return NSPoint(x: x, y: y)
        }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? .zero
        return NSPoint(x: visible.midX - size.width / 2, y: visible.minY + 80)
    }
}
