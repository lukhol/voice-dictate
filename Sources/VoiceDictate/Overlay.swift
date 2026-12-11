import AppKit

/// Floating live preview near the text cursor. Never takes focus, so the target app keeps the cursor.
final class Overlay {
    private static let maxWidth: CGFloat = 520
    private static let padding: CGFloat = 12
    private static let font = NSFont.systemFont(ofSize: 14)
    private static let statusRowHeight: CGFloat = 16
    private static let statusRowGap: CGFloat = 6
    /// Share of the screen height the text may take; longer text keeps its end, the newest words.
    private static let maxScreenShare: CGFloat = 0.4

    private let panel: NSPanel
    private let label = NSTextField(wrappingLabelWithString: "")
    private let spinner = NSProgressIndicator()
    private let status = NSTextField(labelWithString: "Correcting…")
    private let background = NSVisualEffectView()
    private var anchor: CGRect?
    private var correcting = false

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

        label.font = Self.font
        label.lineBreakMode = .byWordWrapping
        label.maximumNumberOfLines = 0
        background.addSubview(label)

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        background.addSubview(spinner)

        status.font = .systemFont(ofSize: 12, weight: .medium)
        status.textColor = .secondaryLabelColor
        status.isHidden = true
        background.addSubview(status)
    }

    /// `caret` is in Accessibility coordinates (origin at the top left of the primary screen); nil when unknown.
    func show(caret: CGRect?) {
        anchor = caret
        setCorrecting(false)
        render(text: "", pending: "Listening…")
        panel.orderFrontRegardless()
    }

    /// `text` in the normal color, `pending` (not cleaned up yet) dimmed after it.
    func update(text: String, pending: String = "") {
        guard !correcting else { return }
        render(text: text, pending: pending)
    }

    /// After the key is released, while the LLM cleans up the whole message.
    func showCorrecting(text: String, pending: String) {
        setCorrecting(true)
        render(text: text, pending: pending)
    }

    func hide() {
        setCorrecting(false)
        panel.orderOut(nil)
    }

    private func setCorrecting(_ on: Bool) {
        correcting = on
        status.isHidden = !on
        if on { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
    }

    private func render(text: String, pending: String) {
        let combined = NSMutableAttributedString()
        if !text.isEmpty { combined.append(Self.styled(text, .labelColor)) }
        if !pending.isEmpty { combined.append(Self.styled((text.isEmpty ? "" : " ") + pending, .secondaryLabelColor)) }
        layout(combined)
    }

    private func layout(_ text: NSAttributedString) {
        let padding = Self.padding
        let width = Self.maxWidth - 2 * padding
        let maxTextHeight = (screen()?.visibleFrame.height ?? 800) * Self.maxScreenShare
        label.attributedStringValue = Self.keepingEnd(of: text, width: width, maxHeight: maxTextHeight)
        label.preferredMaxLayoutWidth = width
        let size = label.sizeThatFits(NSSize(width: width, height: .greatestFiniteMagnitude))
        let labelSize = NSSize(width: min(width, max(ceil(size.width), 120)), height: ceil(size.height))
        label.frame = NSRect(origin: NSPoint(x: padding, y: padding), size: labelSize)

        var height = labelSize.height + 2 * padding
        if correcting {
            let rowY = padding + labelSize.height + Self.statusRowGap
            spinner.frame = NSRect(x: padding, y: rowY, width: Self.statusRowHeight, height: Self.statusRowHeight)
            status.sizeToFit()
            status.frame.origin = NSPoint(x: padding + Self.statusRowHeight + 6, y: rowY + (Self.statusRowHeight - status.frame.height) / 2)
            height += Self.statusRowHeight + Self.statusRowGap
        }
        let frameSize = NSSize(width: labelSize.width + 2 * padding, height: height)
        panel.setFrame(NSRect(origin: origin(for: frameSize), size: frameSize), display: true)
    }

    /// Long dictations: drops words from the start until the text fits, so the newest words stay visible.
    private static func keepingEnd(of text: NSAttributedString, width: CGFloat, maxHeight: CGFloat) -> NSAttributedString {
        var body = text
        var shown = text
        while height(of: shown, width: width) > maxHeight && body.length > 80 {
            let string = body.string as NSString
            let from = string.length / 5
            let space = string.range(of: " ", range: NSRange(location: from, length: string.length - from))
            let cut = space.location == NSNotFound ? from : space.location + 1
            body = body.attributedSubstring(from: NSRange(location: cut, length: string.length - cut))
            let trimmed = NSMutableAttributedString(attributedString: styled("… ", .secondaryLabelColor))
            trimmed.append(body)
            shown = trimmed
        }
        return shown
    }

    private static func height(of text: NSAttributedString, width: CGFloat) -> CGFloat {
        ceil(text.boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude),
                               options: [.usesLineFragmentOrigin, .usesFontLeading]).height)
    }

    private static func styled(_ text: String, _ color: NSColor) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
    }

    private var caretBottomLeft: NSPoint? {
        guard let caret = anchor, caret.width >= 0, caret.height > 0 else { return nil }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return NSPoint(x: caret.minX, y: primaryHeight - caret.maxY)
    }

    private func screen() -> NSScreen? {
        let point = caretBottomLeft ?? NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main
    }

    /// Below the caret, or above it when there is no room below; centered near the bottom without a caret.
    private func origin(for size: NSSize) -> NSPoint {
        let visible = screen()?.visibleFrame ?? .zero
        guard let caret = anchor, let caretBottom = caretBottomLeft?.y else {
            return NSPoint(x: visible.midX - size.width / 2, y: visible.minY + 80)
        }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        var y = caretBottom - size.height - 6
        if y < visible.minY { y = min(primaryHeight - caret.minY + 6, visible.maxY - size.height) }
        let x = min(max(caret.minX, visible.minX + 8), visible.maxX - size.width - 8)
        return NSPoint(x: x, y: y)
    }
}
