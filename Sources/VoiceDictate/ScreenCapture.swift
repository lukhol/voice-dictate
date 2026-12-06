import AppKit
import ScreenCaptureKit

/// Optional: a picture of the front window, for apps whose text the Accessibility API can't read
/// (Electron apps, canvases, images). Needs the Screen Recording permission.
enum ScreenCapture {
    private static let maxWidth: CGFloat = 1280

    static func frontWindowJPEG(pid: pid_t) async -> Data? {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            guard let window = content.windows
                .filter({ $0.owningApplication?.processID == pid && $0.isOnScreen && $0.frame.width > 100 })
                .max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height })
            else { return nil }
            let filter = SCContentFilter(desktopIndependentWindow: window)
            let config = SCStreamConfiguration()
            let scale = min(1, maxWidth / window.frame.width)
            config.width = Int(window.frame.width * scale)
            config.height = Int(window.frame.height * scale)
            config.showsCursor = false
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            return NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.6])
        } catch {
            Log.info("screenshot failed: \(error)")
            return nil
        }
    }
}
