import Foundation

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

public enum HotkeyIntent: String, Sendable { case toggle, audio, screen, cancel }

public struct RecordingShortcuts: Sendable {
    private var dictation: HotkeyGestureRecognizer
    private var audio: HotkeyGestureRecognizer
    private var screen: HotkeyGestureRecognizer

    public init(settings: AppSettings) {
        dictation = HotkeyGestureRecognizer(binding: settings.hotkey)
        audio = HotkeyGestureRecognizer(binding: settings.audioHotkey)
        screen = HotkeyGestureRecognizer(binding: settings.screenHotkey)
    }

    public mutating func handle(_ event: HotkeyEvent, active: Bool) -> HotkeyGestureRecognizer.Decision {
        // All recognizers must see every key to disqualify modifier taps used in chords.
        let first = dictation.handle(event, active: active)
        let second = audio.handle(event, active: active)
        let third = screen.handle(event, active: active)
        return .init(intent: first.intent ?? (second.intent == .toggle ? .audio : third.intent == .toggle ? .screen : nil),
                     swallow: first.swallow || second.swallow || third.swallow)
    }
}

public struct HotkeyGestureRecognizer: Sendable {
    public struct Decision: Equatable {
        public var intent: HotkeyIntent?
        public var swallow = false
    }

    public let binding: HotkeyBinding
    private var modifierDown = false
    private var swallowingCombo = false
    private let comboFlags: UInt64
    private var globeDown = false
    private var lastFnToggle: Double?
    var modifierIsHeld: Bool { modifierDown || globeDown }
    private var began: Double?
    /// For a chord: its modifiers were all held, and nothing else, while the key was down.
    private var chordHeld = false
    private var swallowingEscape = false

    public init(binding: HotkeyBinding = .init()) {
        self.binding = binding
        if case .keyCombo(_, let mods) = binding { comboFlags = mods.reduce(0) { $0 | $1.flag } }
        else { comboFlags = 0 }
    }

    public mutating func handle(_ event: HotkeyEvent, active: Bool) -> Decision {
        guard event.source != HotkeyEvent.stenoSource else { return Decision() }

        if event.code == 53 && (active || swallowingEscape) && !swallowingCombo {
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
        if case let .keyCombo(code, _) = binding {
            guard event.code == code else { return Decision() }
            switch event.kind {
            case .keyDown:
                if event.isRepeat { return Decision(swallow: swallowingCombo) }
                // Secure Keyboard Entry can hide a release. A fresh press must
                // qualify on its own, even if we never saw its predecessor end.
                swallowingCombo = false
                guard event.flags & HotkeyBinding.Modifier.mask == comboFlags else { return Decision() }
                swallowingCombo = true
                return Decision(intent: .toggle, swallow: true)
            case .keyUp:
                defer { swallowingCombo = false }
                return Decision(swallow: swallowingCombo)
            case .flagsChanged: return Decision()
            }
        }
        let key: HotkeyBinding.Key, chord: UInt64
        switch binding {
        case .modifierTap(let tapped): key = tapped; chord = 0
        case let .modifierChord(tapped, modifiers): key = tapped; chord = modifiers.reduce(0) { $0 | $1.flag }
        case .keyCombo: return Decision()
        }
        guard !event.isRepeat else { return Decision() }
        let wasDown = modifierDown || globeDown
        let otherModifiers = (HotkeyBinding.Modifier.mask | HotkeyEvent.fnFlag) & ~key.flag
        if event.kind == .flagsChanged && event.code == key.code {
            let down = event.flags & key.flag != 0 && event.flags & key.leftFlag == 0
            guard down != modifierDown else { return Decision() }
            modifierDown = down
        } else if key == .fn && event.code == 179 && event.kind != .flagsChanged {
            globeDown = event.kind == .keyDown
        } else if chord != 0 && wasDown && event.kind == .flagsChanged && (54...63).contains(event.code) {
            // A chord's modifiers can go down or up while its key is held.
            let held = event.flags & otherModifiers
            if held & ~chord != 0 { began = nil } else if held == chord { chordHeld = true }
            return Decision()
        } else {
            began = nil
            return Decision()
        }
        let isDown = modifierDown || globeDown
        if isDown && !wasDown {
            let held = event.flags & otherModifiers
            began = held & ~chord == 0 ? event.time : nil
            chordHeld = held == chord
        }
        if wasDown && !isDown {
            defer { began = nil; chordHeld = false }
            guard let began, chordHeld, (0...1).contains(event.time - began) else { return Decision() }
            if key == .fn {
                // Some keyboards send a complete second globe gesture just after the first release.
                if let lastFnToggle, (0..<0.06).contains(event.time - lastFnToggle) { return Decision() }
                lastFnToggle = event.time
            }
            return Decision(intent: .toggle)
        }
        return Decision()
    }
}
