import Foundation

/// The models Settings offers as one-click choices. Any other model ID still works
/// through the Custom option.
public enum ModelCatalog {
    public struct TranscriptionChoice: Sendable, Identifiable, Equatable {
        public var id: String { model }
        public let name: String
        public let model: String
        public let providerID: String
    }

    /// A cleanup model with the request settings it runs with.
    public struct CleanupChoice: Sendable, Identifiable, Equatable {
        /// Stable identifier, also accepted by the command line and the live corpus.
        public let id: String
        public let name: String
        public let provider: Provider
        public let model: String
        public let extraBody: [String: JSONValue]
        public let timeoutSeconds: Double

        /// The cleanup settings for this choice, keeping the on/off switch.
        public func applied(to settings: CleanupSettings) -> CleanupSettings {
            var next = settings
            next.providerID = provider.id
            next.model = model
            next.extraBody = extraBody
            next.timeoutSeconds = timeoutSeconds
            return next
        }
    }

    public static let transcription: [TranscriptionChoice] = [
        .init(name: "Nemotron 3.5 Transcribe 30B", model: TranscriptionSettings.defaultModel, providerID: Provider.deepInfra.id),
        .init(name: "Nemotron 3.5 ASR Streaming 0.6B", model: "nvidia/Nemotron-3.5-ASR-Streaming-Multilingual-0.6b",
              providerID: Provider.deepInfra.id),
        .init(name: "Qwen3 ASR 1.7B", model: "Qwen/Qwen3-ASR-1.7B", providerID: Provider.deepInfra.id),
        .init(name: "Qwen3 ASR 0.6B", model: "Qwen/Qwen3-ASR-0.6B", providerID: Provider.deepInfra.id),
        .init(name: "Whisper Large v3", model: "openai/whisper-large-v3", providerID: Provider.deepInfra.id),
        .init(name: "Whisper Large v3 Turbo", model: "openai/whisper-large-v3-turbo", providerID: Provider.deepInfra.id)
    ]

    private static let noReasoning: [String: JSONValue] = ["reasoning_effort": .string("none")]

    private static func deepInfra(_ id: String, _ name: String, _ model: String, timeout: Double = 6,
                                  extraBody: [String: JSONValue] = noReasoning) -> CleanupChoice {
        CleanupChoice(id: id, name: name, provider: .deepInfra, model: model, extraBody: extraBody, timeoutSeconds: timeout)
    }

    /// Request settings per Claude model, from the Messages API docs: Opus 5.5 can't
    /// turn thinking off, Sonnet 5.5's lowest setting is `between_tools`, and
    /// Haiku 5.5 accepts `disabled` at effort `high` or below. Sampling parameters
    /// are omitted. `max_tokens` is the floor for each request.
    private static func claude(_ id: String, _ name: String, _ model: String, thinking: String, maxTokens: Int,
                               fast: Bool = false, timeout: Double) -> CleanupChoice {
        var body: [String: JSONValue] = [
            "thinking": .object(["type": .string(thinking)]),
            "output_config": .object(["effort": .string("low")]),
            "max_tokens": .number(Decimal(maxTokens))
        ]
        if fast { body["speed"] = .string("fast") }
        return CleanupChoice(id: id, name: name, provider: .anthropic, model: model, extraBody: body, timeoutSeconds: timeout)
    }

    public static let cleanup: [CleanupChoice] = [
        deepInfra("nemotron-3.5-lightning", "Nemotron 3.5 Lightning", "nvidia/NVIDIA-Nemotron-3.5-Lightning"),
        deepInfra("glm-5.3-flash", "GLM 5.3 Flash", "zai-org/GLM-5.3-Flash"),
        // GLM 5.3 writes its reasoning into the reply with `none`; `low` keeps it out.
        deepInfra("glm-5.3", "GLM 5.3", "zai-org/GLM-5.3", timeout: 10,
                  extraBody: ["reasoning_effort": .string("low"), "max_tokens": .number(1024)]),
        deepInfra("deepseek-v4.1-flash-1017", "DeepSeek V4.1 Flash 1017", "deepseek-ai/DeepSeek-V4.1-Flash-1017", timeout: 10),
        deepInfra("deepseek-v4-flash-0423", "DeepSeek V4 Flash 0423", "deepseek-ai/DeepSeek-V4-Flash", timeout: 10),
        // Inkling 2 Small reasons whatever the setting, so it needs room for that.
        deepInfra("inkling-2-small", "Inkling 2 Small", "thinkingmachines/Inkling-2-Small",
                  extraBody: ["reasoning_effort": .string("none"), "max_tokens": .number(1024)]),
        deepInfra("inkling-2-mini", "Inkling 2 Mini", "thinkingmachines/Inkling-2-Mini"),
        deepInfra("nemotron-3.5-super-vl", "Nemotron 3.5 Super VL", "nvidia/NVIDIA-Nemotron-3.5-Super-VL", timeout: 10),
        deepInfra("nemotron-3-ultra", "Nemotron 3 Ultra", "nvidia/NVIDIA-Nemotron-3-Ultra-550B-A55B", timeout: 12),
        deepInfra("kimi-k3.1-pro", "Kimi K3.1 Pro", "moonshotai/Kimi-K3.1-Pro", timeout: 12),
        deepInfra("mimo-v2.6-flash", "MiMo V2.6 Flash", "XiaomiMiMo/MiMo-V2.6-Flash"),
        deepInfra("mimo-v2.6-pro", "MiMo V2.6 Pro", "XiaomiMiMo/MiMo-V2.6-Pro", timeout: 12),
        claude("claude-opus-5-5", "Claude Opus 5.5", "claude-opus-5-5", thinking: "adaptive", maxTokens: 2048, timeout: 15),
        claude("claude-opus-5-5-fast", "Claude Opus 5.5 Fast", "claude-opus-5-5", thinking: "adaptive", maxTokens: 2048,
               fast: true, timeout: 12),
        claude("claude-sonnet-5-5", "Claude Sonnet 5.5", "claude-sonnet-5-5", thinking: "between_tools", maxTokens: 1024, timeout: 10),
        claude("claude-haiku-5-5", "Claude Haiku 5.5", "claude-haiku-5-5", thinking: "disabled", maxTokens: 1024, timeout: 8)
    ]

    public static func cleanup(id: String) -> CleanupChoice? { cleanup.first { $0.id == id } }

    /// The default cleanup model: the cheapest Claude model that passes the full
    /// committed live corpus.
    public static var defaultCleanup: CleanupChoice { cleanup(id: "claude-sonnet-5-5")! }

    /// Used instead of a Claude model while no Anthropic key is saved, so cleanup
    /// keeps working with only the DeepInfra key. It passes the full corpus too.
    public static var keylessCleanup: CleanupChoice { cleanup(id: "glm-5.3-flash")! }

    /// The catalog entry these settings were picked from, or nil for a custom model.
    public static func cleanupChoice(for settings: CleanupSettings) -> CleanupChoice? {
        cleanup.first { $0.provider.id == settings.providerID && $0.model == settings.model && $0.extraBody == settings.extraBody }
    }
}
