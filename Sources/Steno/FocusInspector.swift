import AppKit
import ApplicationServices
import StenoCore

struct FocusInspection: Sendable {
    let appID: String?
    let accessible: Bool
    var facts = FocusFacts()

    var description: String {
        let names = facts.attributes.sorted().joined(separator: ",")
        return "app=\(appID ?? "unavailable") accessibility=\(accessible) verdict=\(facts.verdict.rawValue) " +
            "window=\(facts.window.rawValue) role=\(facts.role ?? "-") subrole=\(facts.subrole ?? "-") " +
            "attributes=[\(names)] error=\(facts.error ?? "-")"
    }
}

enum FocusInspector {
    static func inspect() async -> FocusInspection {
        let target = NSWorkspace.shared.frontmostApplication
        var snapshot = FocusInspection(appID: target?.bundleIdentifier, accessible: AXIsProcessTrusted())
        guard snapshot.accessible else {
            snapshot.facts.error = "Accessibility unavailable"
            return snapshot
        }
        guard let target else {
            snapshot.facts.error = "No frontmost application"
            return snapshot
        }
        snapshot.facts = await read(pid: target.processIdentifier)
        return snapshot
    }

    // These synchronous AX messages run off the main actor. Each element has its own timeout.
    @concurrent private static func read(pid: pid_t) async -> FocusFacts {
        var facts = FocusFacts()
        do {
            let app = AXUIElementCreateApplication(pid)
            try require(AXUIElementSetMessagingTimeout(app, 0.1), "application timeout")
            var window: CFTypeRef?
            let status = AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &window)
            if status == .noValue {
                // Finder's desktop has no focused window. Unsupported/timeouts are inconclusive.
                facts.window = .absent
                return facts
            }
            try require(status, "AXFocusedWindow")
            guard let window, CFGetTypeID(window) == AXUIElementGetTypeID() else {
                throw ReadError(message: "Invalid AXFocusedWindow")
            }
            facts.window = .present
            let value = try attribute(kAXFocusedUIElementAttribute, of: app)
            guard CFGetTypeID(value) == AXUIElementGetTypeID() else { throw ReadError(message: "Invalid AXFocusedUIElement") }
            let element = value as! AXUIElement
            try require(AXUIElementSetMessagingTimeout(element, 0.1), "element timeout")
            facts.role = try attribute(kAXRoleAttribute, of: element) as? String
            var names: CFArray?
            try require(AXUIElementCopyAttributeNames(element, &names), "attribute names")
            guard let list = names as? [String] else { throw ReadError(message: "Invalid attribute names") }
            facts.attributes = Set(list)
            if facts.attributes.contains(kAXSubroleAttribute) {
                var subrole: CFTypeRef?
                let result = AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subrole)
                try require(result, "AXSubrole")
                facts.subrole = subrole as? String
            }
        } catch { facts.error = error.localizedDescription }
        return facts
    }

    nonisolated private struct ReadError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    nonisolated private static func require(_ result: AXError, _ name: String) throws {
        if result != .success { throw ReadError(message: "\(name) AXError \(result.rawValue)") }
    }

    nonisolated private static func attribute(_ name: String, of element: AXUIElement) throws -> CFTypeRef {
        var value: CFTypeRef?
        try require(AXUIElementCopyAttributeValue(element, name as CFString, &value), name)
        guard let value else { throw ReadError(message: "Missing \(name)") }
        return value
    }
}
