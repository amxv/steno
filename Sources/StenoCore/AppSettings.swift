import Foundation

/// The request format a provider speaks.
public enum ProviderKind: String, Codable, Sendable {
    /// `audio/transcriptions` and `chat/completions`.
    case openAI
    /// The Anthropic Messages API, `messages`. Cleanup only.
    case anthropic
}

public struct Provider: Codable, Identifiable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var baseURL: URL
    public var kind: ProviderKind

    public static let deepInfra = Provider(id: "deepinfra", name: "DeepInfra",
                                           baseURL: URL(string: "https://api.deepinfra.com/v1/openai")!)
    public static let anthropic = Provider(id: "anthropic", name: "Anthropic",
                                           baseURL: URL(string: "https://api.anthropic.com/v1")!, kind: .anthropic)

    public init(id: String, name: String, baseURL: URL, kind: ProviderKind = .openAI) {
        self.id = id
        self.name = name
        self.baseURL = baseURL
        self.kind = kind
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decodeIfPresent(String.self, forKey: .id) ?? Self.deepInfra.id
        name = try fields.decodeIfPresent(String.self, forKey: .name) ?? Self.deepInfra.name
        baseURL = try fields.decodeIfPresent(URL.self, forKey: .baseURL) ?? Self.deepInfra.baseURL
        kind = try fields.decodeIfPresent(ProviderKind.self, forKey: .kind) ?? .openAI
    }
}

public struct TranscriptionModel: Codable, Sendable, Equatable {
    public var providerID: String
    public var model: String

    public init(providerID: String, model: String) {
        self.providerID = providerID
        self.model = model
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        providerID = try fields.decodeIfPresent(String.self, forKey: .providerID) ?? Provider.deepInfra.id
        model = try fields.decodeIfPresent(String.self, forKey: .model) ?? TranscriptionSettings.defaultFallback.model
    }
}

public struct TranscriptionSettings: Codable, Sendable, Equatable {
    private enum CodingKeys: String, CodingKey { case providerID, model, language, fallback, hedgeDelaySeconds, defaultsRevision }
    public static let defaultModel = "nvidia/NVIDIA-Nemotron-3.5-Transcribe-30B-A4B"
    public static var knownModels: [String] { ModelCatalog.transcription.map(\.model) }
    /// Bumped when the default model changes. Files from before revision 2 still
    /// hold `Qwen/Qwen3-ASR-1.7B` from the original default, which moves to
    /// `defaultModel` once. Any other model, or a later save, is kept.
    static let currentDefaultsRevision = 2
    static let retiredDefaultModel = "Qwen/Qwen3-ASR-1.7B"
    public var providerID = Provider.deepInfra.id
    public var model = defaultModel
    public var language = "en"
    public static let defaultFallback = TranscriptionModel(providerID: Provider.deepInfra.id, model: "openai/whisper-large-v3-turbo")
    public var fallback: TranscriptionModel? = defaultFallback
    public var hedgeDelaySeconds = 3.0
    public var primary: TranscriptionModel { .init(providerID: providerID, model: model) }

    public init() {}
    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        providerID = try fields.decodeIfPresent(String.self, forKey: .providerID) ?? providerID
        model = try fields.decodeIfPresent(String.self, forKey: .model) ?? model
        language = try fields.decodeIfPresent(String.self, forKey: .language) ?? language
        if fields.contains(.fallback) { fallback = try fields.decodeIfPresent(TranscriptionModel.self, forKey: .fallback) }
        hedgeDelaySeconds = try fields.decodeIfPresent(Double.self, forKey: .hedgeDelaySeconds) ?? hedgeDelaySeconds
        let revision = try fields.decodeIfPresent(Int.self, forKey: .defaultsRevision) ?? 1
        if revision < 2, providerID == Provider.deepInfra.id, model == Self.retiredDefaultModel { model = Self.defaultModel }
    }

    public func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(providerID, forKey: .providerID)
        try fields.encode(model, forKey: .model)
        try fields.encode(language, forKey: .language)
        try fields.encode(fallback, forKey: .fallback)
        try fields.encode(hedgeDelaySeconds, forKey: .hedgeDelaySeconds)
        try fields.encode(Self.currentDefaultsRevision, forKey: .defaultsRevision)
    }
}

public enum SettingsError: LocalizedError {
    case newerSchema(Int)
    case unknownProvider
    public var errorDescription: String? {
        switch self {
        case let .newerSchema(version): "Settings schema \(version) requires a newer version of steno."
        case .unknownProvider: "The selected provider is missing from Settings."
        }
    }
}

public struct AppSettings: Codable, Sendable, Equatable {
    public static let currentSchema = 1
    public private(set) var schemaVersion = currentSchema
    public var providers = [Provider.deepInfra, Provider.anthropic]
    public var transcription = TranscriptionSettings()
    public var cleanup = CleanupSettings()
    public var hotkey = HotkeyBinding()
    public var audioHotkey = HotkeyBinding.modifierChord(.fn, [.control])
    /// Starts a screen recording. This or the dictation shortcut stops it.
    public var screenHotkey = HotkeyBinding.modifierChord(.fn, [.shift])
    public var includeSystemAudio = false
    public var launchAtLogin = false
    /// The Claude Console organization whose API balance is shown; nil shows the one holding the most.
    public var creditsOrganizationID: String?

    public init() {}
    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        let version = try fields.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchema
        guard version <= Self.currentSchema else { throw SettingsError.newerSchema(version) }
        providers = try fields.decodeIfPresent([Provider].self, forKey: .providers) ?? providers
        transcription = try fields.decodeIfPresent(TranscriptionSettings.self, forKey: .transcription) ?? transcription
        cleanup = try fields.decodeIfPresent(CleanupSettings.self, forKey: .cleanup) ?? cleanup
        hotkey = try fields.decodeIfPresent(HotkeyBinding.self, forKey: .hotkey) ?? hotkey
        audioHotkey = try fields.decodeIfPresent(HotkeyBinding.self, forKey: .audioHotkey) ?? audioHotkey
        if audioHotkey == hotkey {
            audioHotkey = AppSettings().audioHotkey
            if audioHotkey == hotkey { audioHotkey = .keyCombo(keyCode: 0, modifiers: [.control, .option, .shift, .command]) }
        }
        screenHotkey = try fields.decodeIfPresent(HotkeyBinding.self, forKey: .screenHotkey) ?? screenHotkey
        let free = [screenHotkey, AppSettings().screenHotkey, .keyCombo(keyCode: 1, modifiers: [.control, .option, .shift, .command]),
                    .modifierChord(.fn, [.option])]
        screenHotkey = free.first { $0 != hotkey && $0 != audioHotkey } ?? screenHotkey
        includeSystemAudio = try fields.decodeIfPresent(Bool.self, forKey: .includeSystemAudio) ?? false
        launchAtLogin = try fields.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? launchAtLogin
        creditsOrganizationID = try fields.decodeIfPresent(String.self, forKey: .creditsOrganizationID)
        // A cleanup model from the catalog brings its provider, for example Anthropic
        // after the default moved to Claude in a file that lists only DeepInfra.
        if !providers.contains(where: { $0.id == cleanup.providerID }),
           let known = [Provider.deepInfra, Provider.anthropic].first(where: { $0.id == cleanup.providerID }) {
            providers.append(known)
        }
    }

    public func provider(id: String) throws -> Provider {
        guard let provider = providers.first(where: { $0.id == id }) else { throw SettingsError.unknownProvider }
        _ = try Provider.validatedBaseURL(provider.baseURL.absoluteString)
        return provider
    }
}

public struct SettingsStore: Sendable {
    public let file: URL
    public init(file: URL = URL.applicationSupportDirectory.appending(path: "steno/settings.json")) {
        self.file = file
    }

    private func existing() throws -> AppSettings? {
        do { return try JSONDecoder().decode(AppSettings.self, from: Data(contentsOf: file)) }
        catch CocoaError.fileReadNoSuchFile { return nil }
    }

    public func load() throws -> AppSettings {
        if let settings = try existing() { return settings }
        let defaults = AppSettings()
        try save(defaults)
        return defaults
    }

    /// The saved settings, or nil before the first save. Unlike `load`, never writes.
    public func read() throws -> AppSettings? { try existing() }

    /// Reads the saved settings, applies `transform` and saves the result while holding
    /// a lock shared with the command line, so neither overwrites a change the other
    /// saved since it last read. Returns the settings as saved.
    @discardableResult
    public func update(_ transform: (inout AppSettings) throws -> Void) throws -> AppSettings {
        try withExclusiveLock(on: file) {
            var settings = try existing() ?? AppSettings()
            try transform(&settings)
            try save(settings)
            return settings
        }
    }

    public func save(_ settings: AppSettings) throws {
        // Refuse to replace a newer or unreadable document, including after startup.
        _ = try existing()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(settings)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
    }
}

public protocol SecretStore: Sendable {
    func key(for providerID: String) async throws -> String?
    func setKey(_ key: String?, for providerID: String) async throws
}
