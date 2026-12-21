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
    private enum CodingKeys: String, CodingKey { case enabled, providerID, model, extraBody, timeoutSeconds, screenContext, customInstructions, defaultsRevision }
    /// Bumped when the default model changes or a catalog model is replaced. A file from
    /// before revision 2 that still holds the original default, Nemotron 3.5 Lightning
    /// with its stock parameters, moves to `ModelCatalog.defaultCleanup` once. One from
    /// before revision 3 that holds a `replacedClaudeModels` entry with its stock
    /// parameters moves to the successor once. Anything else is kept.
    static let currentDefaultsRevision = 3
    static let retiredDefault = (providerID: Provider.deepInfra.id, model: "nvidia/NVIDIA-Nemotron-3.5-Lightning",
                                 extraBody: ["reasoning_effort": JSONValue.string("none")])
    /// Claude models a newer version replaced in the catalog, with the parameters they
    /// were offered with. Opus 5.5 Fast has its own parameters and is still offered.
    static let replacedClaudeModels: [(model: String, extraBody: [String: JSONValue], successorID: String)] = [
        ("claude-opus-5-5", ["thinking": .object(["type": .string("adaptive")]),
                             "output_config": .object(["effort": .string("low")]), "max_tokens": .number(2048)], "claude-opus-5-6"),
        ("claude-sonnet-5-5", ["thinking": .object(["type": .string("between_tools")]),
                               "output_config": .object(["effort": .string("low")]), "max_tokens": .number(1024)], "claude-sonnet-5-6")
    ]

    public var enabled = true
    public var providerID = ModelCatalog.defaultCleanup.provider.id
    public var model = ModelCatalog.defaultCleanup.model
    public var extraBody = ModelCatalog.defaultCleanup.extraBody
    public var timeoutSeconds = ModelCatalog.defaultCleanup.timeoutSeconds
    /// Sends a screenshot of the window being dictated into, and the names read from
    /// it, with each cleanup request. Off sends only the transcript, as before.
    public var screenContext = true
    /// The user's own rules for cleanup, sent with every request. Empty sends none.
    public var customInstructions = ""
    /// Longer instructions are cut to this many characters in the prompt.
    public static let customInstructionsLimit = 2000

    public init() {}
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? enabled
        providerID = try c.decodeIfPresent(String.self, forKey: .providerID) ?? providerID
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? model
        let savedBody = try c.decodeIfPresent([String: JSONValue].self, forKey: .extraBody)
        extraBody = savedBody ?? extraBody
        timeoutSeconds = try c.decodeIfPresent(Double.self, forKey: .timeoutSeconds) ?? timeoutSeconds
        screenContext = try c.decodeIfPresent(Bool.self, forKey: .screenContext) ?? screenContext
        customInstructions = try c.decodeIfPresent(String.self, forKey: .customInstructions) ?? customInstructions
        let revision = try c.decodeIfPresent(Int.self, forKey: .defaultsRevision) ?? 1
        if revision < 2, providerID == Self.retiredDefault.providerID, model == Self.retiredDefault.model,
           extraBody == Self.retiredDefault.extraBody {
            self = ModelCatalog.defaultCleanup.applied(to: CleanupSettings())
            self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
            screenContext = try c.decodeIfPresent(Bool.self, forKey: .screenContext) ?? true
            customInstructions = try c.decodeIfPresent(String.self, forKey: .customInstructions) ?? ""
        }
        if revision < 3, providerID == Provider.anthropic.id,
           let replaced = Self.replacedClaudeModels.first(where: { $0.model == model && (savedBody ?? $0.extraBody) == $0.extraBody }),
           let successor = ModelCatalog.cleanup(id: replaced.successorID) {
            self = successor.applied(to: self)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(providerID, forKey: .providerID)
        try c.encode(model, forKey: .model)
        try c.encode(extraBody, forKey: .extraBody)
        try c.encode(timeoutSeconds, forKey: .timeoutSeconds)
        try c.encode(screenContext, forKey: .screenContext)
        try c.encode(customInstructions, forKey: .customInstructions)
        try c.encode(Self.currentDefaultsRevision, forKey: .defaultsRevision)
    }
}
