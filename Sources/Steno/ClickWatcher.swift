import AppKit
import ApplicationServices
import StenoCore

/// Notes what the user clicks while the screen is recorded, by the name Accessibility gives it,
/// so that "this button" means something to an agent. It never asks for what is in a field.
final class ClickWatcher {
    struct Click: Sendable {
        let time: Date
        let on: String
        let right: Bool
    }

    private(set) var clicks: [Click] = []
    private var monitor: Any?
    /// One at a time, in the order of the clicks.
    private var reading: Task<Void, Never>?

    init() {
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            let right = event.type == .rightMouseDown
            let time = Date.now.addingTimeInterval(event.timestamp - ProcessInfo.processInfo.systemUptime)
            // Accessibility counts from the top left of the first display, AppKit from its bottom left.
            let place = NSEvent.mouseLocation
            let point = CGPoint(x: place.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - place.y)
            MainActor.assumeIsolated { self?.note(point, time: time, right: right) }
        }
    }

    private func note(_ point: CGPoint, time: Date, right: Bool) {
        let before = reading
        // Look now, the click may close what was clicked. Only storing waits for the click before.
        reading = Task {
            let on = await ClickedElement.find(at: point)
            await before?.value
            if let on { clicks.append(Click(time: time, on: on, right: right)) }
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

nonisolated enum ClickedElement {
    private static let actionable: Set<String> = [
        kAXButtonRole, kAXCheckBoxRole, kAXRadioButtonRole, kAXPopUpButtonRole, kAXMenuButtonRole, kAXMenuItemRole,
        kAXMenuBarItemRole, kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole, kAXSliderRole, kAXDisclosureTriangleRole,
        "AXLink", "AXTab", "AXSwitch"
    ]
    /// The words in these are the user's own.
    private static let fields: Set<String> = [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole]

    @concurrent static func find(at point: CGPoint) async -> String? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.2)
        var found: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &found) == .success,
              let first = found else { return nil }
        var pid: pid_t = 0
        AXUIElementGetPid(first, &pid)
        guard pid != getpid(), let app = NSRunningApplication(processIdentifier: pid) else { return nil }
        let name = app.localizedName ?? "an app"
        guard !ScreenContextCapture.excludedApps.contains(app.bundleIdentifier ?? "") else { return "something in \(name)" }
        var element: AXUIElement? = first
        var label: String?
        for _ in 0..<6 {
            guard let current = element else { break }
            AXUIElementSetMessagingTimeout(current, 0.1)
            let role = text(current, kAXRoleAttribute) ?? ""
            if role == kAXWindowRole || role == "AXWebArea" { break }
            label = label ?? self.label(current, role: role)
            if actionable.contains(role) {
                let kind = text(current, kAXRoleDescriptionAttribute) ?? "control"
                if let label { return "\"\(label)\" \(kind) in \(name)" }
                return "a \(kind) in \(name)" + (fields.contains(role) ? "" : window(of: first))
            }
            var parent: CFTypeRef?
            guard AXUIElementCopyAttributeValue(current, kAXParentAttribute as CFString, &parent) == .success,
                  let parent, CFGetTypeID(parent) == AXUIElementGetTypeID() else { break }
            element = (parent as! AXUIElement)
        }
        return label.map { "\"\($0)\" in \(name)" } ?? "somewhere in \(name)" + window(of: first)
    }

    /// Says at least where, when nothing names what was clicked.
    private static func window(of element: AXUIElement) -> String {
        var window: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXWindowAttribute as CFString, &window) == .success,
              let window, CFGetTypeID(window) == AXUIElementGetTypeID(),
              let title = text(window as! AXUIElement, kAXTitleAttribute)?.shortened(), !title.isEmpty else { return "" }
        return ", window \"\(title)\""
    }

    /// What names an element. Of values only plain labels count, never what is in a field.
    private static func label(_ element: AXUIElement, role: String) -> String? {
        var names = [kAXTitleAttribute, kAXDescriptionAttribute, kAXPlaceholderValueAttribute]
        if role == kAXStaticTextRole { names.append(kAXValueAttribute) }
        for name in names {
            if let words = text(element, name)?.shortened(), !words.isEmpty { return words }
        }
        return nil
    }

    private static func text(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }
}

private nonisolated extension String {
    /// One line that is short enough for a name.
    func shortened(to length: Int = 60) -> String {
        let line = split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.count > length ? line.prefix(length - 1) + "…" : line
    }
}
