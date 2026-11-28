import Foundation

public enum JSONValue: Codable, Sendable, Equatable {
    case null, bool(Bool), number(Decimal), string(String), array([Self]), object([String: Self])

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let value = try? c.decode(Bool.self) { self = .bool(value) }
        else if let value = try? c.decode(String.self) { self = .string(value) }
        else if let value = try? c.decode(Decimal.self) { self = .number(value) }
        else if let value = try? c.decode([Self].self) { self = .array(value) }
        else { self = .object(try c.decode([String: Self].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let value): try c.encode(value)
        case .number(let value): try c.encode(value)
        case .string(let value): try c.encode(value)
        case .array(let value): try c.encode(value)
        case .object(let value): try c.encode(value)
        }
    }
}

public struct CleanupSettings: Codable, Sendable, Equatable {
    public var enabled = true
    public var providerID = Provider.deepInfra.id
    public var model = "nvidia/NVIDIA-Nemotron-3.5-Lightning"
    public var extraBody: [String: JSONValue] = ["reasoning_effort": .string("none")]
    public var timeoutSeconds: Double = 6

    public init() {}
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? enabled
        providerID = try c.decodeIfPresent(String.self, forKey: .providerID) ?? providerID
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? model
        extraBody = try c.decodeIfPresent([String: JSONValue].self, forKey: .extraBody) ?? extraBody
        timeoutSeconds = try c.decodeIfPresent(Double.self, forKey: .timeoutSeconds) ?? timeoutSeconds
    }
}
