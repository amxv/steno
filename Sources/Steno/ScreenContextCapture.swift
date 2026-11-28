import AppKit
import ApplicationServices
import ImageIO
import OSLog
import ScreenCaptureKit
import StenoCore
import UniformTypeIdentifiers

/// Reads the frontmost window when a recording starts: a screenshot through
/// ScreenCaptureKit, when Screen Recording is allowed, and the names and terms in
/// its accessibility tree. It runs while the user speaks; cleanup uses whatever
/// is ready at that point and never waits for it.
enum ScreenContextCapture {
    /// Apps whose windows are never read.
    static let excludedApps: Set<String> = [
        "com.1password.1password", "com.agilebits.onepassword7", "com.bitwarden.desktop", "com.apple.Passwords",
        "com.apple.keychainaccess", "com.lastpass.LastPass", "com.apple.systempreferences"
    ]
    private static let log = Logger(subsystem: "com.amxv.steno", category: "screen-context")

    /// Reads `app`, by default the frontmost one. Nil when the app is steno or
    /// excluded, when a password field has focus, or when nothing could be read.
    static func capture(_ app: NSRunningApplication? = NSWorkspace.shared.frontmostApplication) async -> ScreenContext? {
        guard let app, app.processIdentifier != getpid(), !excludedApps.contains(app.bundleIdentifier ?? "") else { return nil }
        let pid = app.processIdentifier
        let start = ContinuousClock.now
        let tree = AXIsProcessTrusted() ? await WindowText.read(pid: pid) : nil
        if tree?.secureFocus == true { return nil }
        async let shot = WindowShot.capture(pid: pid, frame: tree?.frame)
        var terms: [String] = []
        if let lines = tree?.lines, !lines.isEmpty {
            // The text passes run off the main actor; the spell checker answers on its own queue.
            let words = await Task.detached(priority: .userInitiated) { ScreenTerms.plainWords(lines) }.value
            let unknown = await SpellCheck.unknownWords(in: words)
            terms = await Task.detached(priority: .userInitiated) { ScreenTerms.extract(lines, unknown: unknown) }.value
        }
        let image = await shot
        let context = ScreenContext(processID: pid, image: image?.data, imageWidth: image?.width ?? 0,
                                    imageHeight: image?.height ?? 0, terms: terms)
        let ms = Int(start.duration(to: .now).secondsValue * 1000)
        log.info("Screen context terms=\(terms.count, privacy: .public) image=\(context.imageWidth, privacy: .public)x\(context.imageHeight, privacy: .public) bytes=\(context.image?.count ?? 0, privacy: .public) nodes=\(tree?.nodes ?? 0, privacy: .public) ms=\(ms, privacy: .public)")
        return context.isEmpty ? nil : context
    }
}

/// The focused window's text, read through Accessibility with a node and time budget.
nonisolated struct WindowText: Sendable {
    var frame: CGRect?
    var lines: [String] = []
    var nodes = 0
    /// The focused element is a password field: nothing is read.
    var secureFocus = false

    static let maxNodes = 4000
    static let maxCharacters = 200_000
    static let budget = Duration.milliseconds(300)

    @concurrent static func read(pid: pid_t) async -> WindowText {
        var result = WindowText()
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.1)
        if let focused = element(app, kAXFocusedUIElementAttribute) {
            AXUIElementSetMessagingTimeout(focused, 0.1)
            var subrole: CFTypeRef?
            if AXUIElementCopyAttributeValue(focused, kAXSubroleAttribute as CFString, &subrole) == .success,
               subrole as? String == kAXSecureTextFieldSubrole {
                result.secureFocus = true
                return result
            }
        }
        guard let window = element(app, kAXFocusedWindowAttribute) else { return result }
        AXUIElementSetMessagingTimeout(window, 0.1)
        result.frame = frame(window)
        var walk = Walk(deadline: .now + budget)
        walk.visit(window, clip: result.frame ?? .infinite)
        result.lines = walk.lines
        result.nodes = walk.nodes
        return result
    }

    private struct Walk {
        let deadline: ContinuousClock.Instant
        var lines: [String] = []
        var nodes = 0
        var characters = 0
        let names = [kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute, kAXValueAttribute,
                     kAXDescriptionAttribute, kAXChildrenAttribute, kAXPositionAttribute, kAXSizeAttribute] as CFArray
        static let skippedRoles: Set<String> = ["AXMenuBar", "AXScrollBar", "AXValueIndicator"]

        /// Document order. Elements outside the window or their scroll area are
        /// scrolled out of view and skipped with their children.
        mutating func visit(_ element: AXUIElement, clip: CGRect) {
            guard nodes < WindowText.maxNodes, characters < WindowText.maxCharacters, ContinuousClock.now < deadline else { return }
            nodes += 1
            AXUIElementSetMessagingTimeout(element, 0.1)
            var values: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(element, names, AXCopyMultipleAttributeOptions(rawValue: 0), &values) == .success,
                  let list = values as? [AnyObject], list.count == 8 else { return }
            let role = list[0] as? String ?? ""
            guard !Self.skippedRoles.contains(role) else { return }
            var clip = clip
            if let box = WindowText.rect(position: list[6], size: list[7]), box.width > 0, box.height > 0 {
                guard box.intersects(clip) else { return }
                if role == "AXScrollArea" || role == "AXWebArea" { clip = clip.intersection(box) }
            }
            let secure = list[1] as? String == kAXSecureTextFieldSubrole
            var seen = Set<String>()
            for index in [2, 3, 4] where !(secure && index == 3) {
                let text = (list[index] as? String) ?? (list[index] as? NSAttributedString)?.string
                guard let text, !text.isEmpty, seen.insert(text).inserted else { continue }
                for line in text.prefix(4000).split(whereSeparator: \.isNewline) where !line.isEmpty {
                    lines.append(String(line))
                    characters += line.count
                }
            }
            for child in list[5] as? [AXUIElement] ?? [] { visit(child, clip: clip) }
        }
    }

    nonisolated private static func element(_ parent: AXUIElement, _ name: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(parent, name as CFString, &value) == .success, let value,
              CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    nonisolated private static func frame(_ element: AXUIElement) -> CGRect? {
        var position: CFTypeRef?
        var size: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &position) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &size) == .success else { return nil }
        return rect(position: position as AnyObject, size: size as AnyObject)
    }

    nonisolated static func rect(position: AnyObject?, size: AnyObject?) -> CGRect? {
        guard let position, let size, CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        var extent = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &point), AXValueGetValue(size as! AXValue, .cgSize, &extent) else { return nil }
        return CGRect(origin: point, size: extent)
    }
}

/// A screenshot of one window, scaled to `ScreenContext.maxImageEdge` and encoded as JPEG.
enum WindowShot {
    struct Shot: Sendable {
        let data: Data
        let width: Int
        let height: Int
    }

    /// Nil without Screen Recording permission or when the window can't be captured.
    /// `frame` is the focused window from Accessibility; without one, the app's
    /// frontmost on-screen window.
    @concurrent static func capture(pid: pid_t, frame: CGRect?) async -> Shot? {
        guard CGPreflightScreenCaptureAccess() else { return nil }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            let windows = content.windows.filter {
                $0.owningApplication?.processID == pid && $0.windowLayer == 0 && $0.frame.width > 40 && $0.frame.height > 40
            }
            let target: SCWindow?
            if let frame {
                target = windows.min { distance($0.frame, frame) < distance($1.frame, frame) }
            } else {
                let front = frontWindowID(pid: pid)
                target = windows.first { $0.windowID == front } ?? windows.first
            }
            guard let target else { return nil }
            let filter = SCContentFilter(desktopIndependentWindow: target)
            let scale = CGFloat(filter.pointPixelScale)
            let pixels = CGSize(width: target.frame.width * scale, height: target.frame.height * scale)
            let factor = min(1, CGFloat(ScreenContext.maxImageEdge) / max(pixels.width, pixels.height))
            let config = SCStreamConfiguration()
            config.width = max(1, Int(pixels.width * factor))
            config.height = max(1, Int(pixels.height * factor))
            config.showsCursor = false
            config.ignoreShadowsSingleWindow = true
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            guard let data = jpeg(image) else { return nil }
            return Shot(data: data, width: image.width, height: image.height)
        } catch {
            return nil
        }
    }

    nonisolated private static func distance(_ a: CGRect, _ b: CGRect) -> CGFloat {
        abs(a.minX - b.minX) + abs(a.minY - b.minY) + abs(a.width - b.width) + abs(a.height - b.height)
    }

    /// The app's frontmost normal window. The window list is ordered front to back
    /// and reading IDs and bounds needs no permission.
    nonisolated private static func frontWindowID(pid: pid_t) -> CGWindowID? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] else { return nil }
        let window = list.first { ($0[kCGWindowOwnerPID as String] as? pid_t) == pid && ($0[kCGWindowLayer as String] as? Int) == 0 }
        return (window?[kCGWindowNumber as String] as? NSNumber).map { CGWindowID($0.uint32Value) }
    }

    nonisolated private static func jpeg(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}

/// Which words the system spell checker doesn't know, checked off the main thread.
enum SpellCheck {
    static func unknownWords(in words: [String]) async -> Set<String> {
        guard !words.isEmpty else { return [] }
        let text = words.joined(separator: " ")
        let once = Once()
        return await withCheckedContinuation { (continuation: CheckedContinuation<Set<String>, Never>) in
            // A spell checker that never answers must not hold the capture.
            DispatchQueue.global().asyncAfter(deadline: .now() + 1) { if once.claim() { continuation.resume(returning: []) } }
            NSSpellChecker.shared.requestChecking(of: text, range: NSRange(location: 0, length: (text as NSString).length),
                                                  types: NSTextCheckingResult.CheckingType.spelling.rawValue, options: nil,
                                                  inSpellDocumentWithTag: 0) { @Sendable _, results, _, _ in
                // Called on a background queue, so this closure must not inherit the main actor.
                let unknown = Set(results.map { (text as NSString).substring(with: $0.range) })
                if once.claim() { continuation.resume(returning: unknown) }
            }
        }
    }

    /// Lets exactly one of two racing callbacks resume a continuation.
    nonisolated private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var claimed = false
        func claim() -> Bool { lock.withLock { defer { claimed = true }; return !claimed } }
    }
}
