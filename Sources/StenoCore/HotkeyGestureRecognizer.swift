import Foundation

public struct HotkeyBinding: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable { case modifierTap }
    public enum Key: String, Codable, Sendable { case fn }
    public var kind: Kind = .modifierTap
    public var key: Key = .fn

    public init() {}
    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        kind = try fields.decodeIfPresent(Kind.self, forKey: .kind) ?? .modifierTap
        key = try fields.decodeIfPresent(Key.self, forKey: .key) ?? .fn
    }
}

public struct HotkeyEvent: Sendable {
    public enum Kind: String, Sendable { case flagsChanged, keyDown, keyUp }
    // Shared with the paste adapter for CGEventField.eventSourceUserData.
    public static let stenoSource: Int64 = 0x5354_454E_4F
    public static let fnFlag: UInt64 = 1 << 23
    public let kind: Kind
    public let code: Int
    public let flags: UInt64
    public let time: Double
    public let isRepeat: Bool
    public let source: Int64

    public init(_ kind: Kind, code: Int, flags: UInt64, time: Double, isRepeat: Bool = false, source: Int64 = 0) {
        self.kind = kind
        self.code = code
        self.flags = flags
        self.time = time
        self.isRepeat = isRepeat
        self.source = source
    }

    /// The monitor transfers only this sanitized value off the tap thread.
    public enum Diagnostic: Sendable, CustomStringConvertible, Equatable {
        case modifier(Kind, Int, UInt64)
        case otherDown, otherUp, otherFlags

        public var description: String {
            switch self {
            case .modifier(let kind, let code, let flags): "\(kind.rawValue) code=\(code) flags=0x\(String(flags, radix: 16))"
            case .otherDown: "other key down"
            case .otherUp: "other key up"
            case .otherFlags: "other flags changed"
            }
        }
    }

    public var diagnostic: Diagnostic {
        if (54...63).contains(code) || code == 179 { return .modifier(kind, code, flags) }
        switch kind {
        case .keyDown: return .otherDown
        case .keyUp: return .otherUp
        case .flagsChanged: return .otherFlags
        }
    }
}

public enum HotkeyIntent: String, Sendable { case toggle, cancel }

public struct HotkeyGestureRecognizer {
    public struct Decision: Equatable {
        public var intent: HotkeyIntent?
        public var swallow = false
    }

    public let binding: HotkeyBinding
    private var fnDown = false
    private var globeDown = false
    private var began: Double?
    private var swallowingEscape = false

    public init(binding: HotkeyBinding = .init()) { self.binding = binding }

    public mutating func handle(_ event: HotkeyEvent, active: Bool) -> Decision {
        guard event.source != HotkeyEvent.stenoSource else { return Decision() }

        if event.code == 53 {
            began = nil
            if event.kind == .keyDown {
                if event.isRepeat { return Decision(swallow: swallowingEscape) }
                swallowingEscape = active
                return Decision(intent: active ? .cancel : nil, swallow: active)
            }
            if event.kind == .keyUp {
                defer { swallowingEscape = false }
                return Decision(swallow: swallowingEscape)
            }
        }
        guard !event.isRepeat else { return Decision() }

        let wasDown = fnDown || globeDown
        switch (binding.key, event.kind, event.code) {
        case (.fn, .flagsChanged, 63):
            let down = event.flags & HotkeyEvent.fnFlag != 0
            guard down != fnDown else { return Decision() }
            fnDown = down
        case (.fn, .keyDown, 179): globeDown = true
        case (.fn, .keyUp, 179): globeDown = false
        default:
            began = nil
            return Decision()
        }
        let isDown = fnDown || globeDown
        if isDown && !wasDown {
            // CGEventFlags shift, control, alternate and command (bits 17 through 20).
            began = event.flags & 0x001E_0000 == 0 ? event.time : nil
        }
        if wasDown && !isDown {
            defer { began = nil }
            if let began, (0...1).contains(event.time - began) { return Decision(intent: .toggle) }
        }
        return Decision()
    }
}
