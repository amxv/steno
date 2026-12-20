import Foundation

public enum HotkeyBinding: Codable, Equatable, Sendable {
    public enum Key: String, Codable, CaseIterable, Sendable {
        case fn, rightCommand, rightOption, rightControl, rightShift

        var code: Int {
            switch self { case .fn: 63; case .rightCommand: 54; case .rightOption: 61; case .rightControl: 62; case .rightShift: 60 }
        }

        var flag: UInt64 {
            switch self {
            case .fn: HotkeyEvent.fnFlag
            case .rightCommand: Modifier.command.flag
            case .rightOption: Modifier.option.flag
            case .rightControl: Modifier.control.flag
            case .rightShift: Modifier.shift.flag
            }
        }

        // NX_DEVICE* masks distinguish a right tap while its left counterpart is held.
        var leftFlag: UInt64 {
            switch self { case .fn: 0; case .rightCommand: 8; case .rightOption: 32; case .rightControl: 1; case .rightShift: 2 }
        }
    }

    public enum Modifier: String, Codable, CaseIterable, Sendable {
        case control, option, shift, command
        var flag: UInt64 {
            switch self { case .control: 1 << 18; case .option: 1 << 19; case .shift: 1 << 17; case .command: 1 << 20 }
        }
        static let mask: UInt64 = 0x001E_0000
    }

    case modifierTap(Key)
    /// A tap of `Key` while exactly these modifiers are held, pressed in either order, such as fn with Control.
    case modifierChord(Key, Set<Modifier>)
    case keyCombo(keyCode: Int, modifiers: Set<Modifier>)

    public init() { self = .modifierTap(.fn) }

    public static let functionKeys = [105: 13, 107: 14, 113: 15, 106: 16, 64: 17, 79: 18, 80: 19, 90: 20]

    static func combination(code: Int, modifiers: [Modifier]) -> Self? {
        guard (0...127).contains(code), !(54...63).contains(code),
              !modifiers.isEmpty || functionKeys[code] != nil else { return nil }
        return .keyCombo(keyCode: code, modifiers: Set(modifiers))
    }

    private enum CodingKeys: String, CodingKey { case kind, key, keyCode, modifiers }
    private enum Kind: String, Codable { case modifierTap, modifierChord, keyCombo }

    static func chord(_ key: Key, modifiers: [Modifier]) -> Self? {
        guard !modifiers.isEmpty, !modifiers.contains(where: { $0.flag == key.flag }) else { return nil }
        return .modifierChord(key, Set(modifiers))
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        switch try fields.decodeIfPresent(Kind.self, forKey: .kind) ?? .modifierTap {
        case .modifierTap: self = .modifierTap(try fields.decodeIfPresent(Key.self, forKey: .key) ?? .fn)
        case .modifierChord:
            let key = try fields.decodeIfPresent(Key.self, forKey: .key) ?? .fn
            let mods = try fields.decodeIfPresent([Modifier].self, forKey: .modifiers) ?? []
            guard let binding = Self.chord(key, modifiers: mods) else {
                throw DecodingError.dataCorruptedError(forKey: .modifiers, in: fields,
                    debugDescription: "A chord needs modifiers other than its own key.")
            }
            self = binding
        case .keyCombo:
            let code = try fields.decode(Int.self, forKey: .keyCode)
            let mods = try fields.decodeIfPresent([Modifier].self, forKey: .modifiers) ?? []
            guard let binding = Self.combination(code: code, modifiers: mods) else {
                throw DecodingError.dataCorruptedError(forKey: .keyCode, in: fields,
                    debugDescription: "Choose a modified key combination or F13 through F20.")
            }
            self = binding
        }
    }

    public func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .modifierTap(let key):
            try fields.encode(Kind.modifierTap, forKey: .kind)
            try fields.encode(key, forKey: .key)
        case let .modifierChord(key, modifiers):
            try fields.encode(Kind.modifierChord, forKey: .kind)
            try fields.encode(key, forKey: .key)
            try fields.encode(Modifier.allCases.filter(modifiers.contains), forKey: .modifiers)
        case let .keyCombo(code, modifiers):
            try fields.encode(Kind.keyCombo, forKey: .kind)
            try fields.encode(code, forKey: .keyCode)
            try fields.encode(Modifier.allCases.filter(modifiers.contains), forKey: .modifiers)
        }
    }
}
