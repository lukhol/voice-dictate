import Foundation

enum LLMProvider: String, Codable {
    case anthropic, openai
}

struct Config: Codable {
    var llmProvider: LLMProvider = .openai
    var anthropicApiKey: String?
    var anthropicModel: String = "claude-haiku-5-5"
    var openaiApiKey: String?
    var openaiModel: String = "gpt-6-luna"
    var openaiBaseURL: String = "https://api.openai.com/v1"
    /// Sent as `reasoning_effort` when set; leave null for models that don't take it.
    var openaiReasoningEffort: String?
    var sttEngine: SpeechEngineKind = .parakeet
    var whisperModel: String = "large-v3-v20240930_turbo"
    /// nil = auto-detect per utterance (mixed English/Polish).
    var language: String?
    var useLLM: Bool = true
    var useScreenshot: Bool = false
    /// Utterances with fewer words skip the LLM, so short ones appear instantly.
    var minWordsForLLM: Int = 4
    var dictionary: [String] = []
    /// Bundle id -> extra style instruction, e.g. "com.tinyspeck.slackmacgap": "casual, no greeting".
    var appStyles: [String: String] = [:]
    /// Apps whose content never leaves the machine (no AX text, no screenshot, no LLM).
    var privateApps: [String] = ["com.1password.1password", "com.apple.keychainaccess", "com.apple.Passwords"]
    /// Tap to start and stop, or hold to talk. Written like "⌃⌥⌘D" or "F18"; null turns it off.
    var hotkey: String? = "⌃⌥⌘D"
    /// Hold right Option to talk.
    var rightOptionKey: Bool = true

    enum CodingKeys: String, CodingKey {
        case llmProvider, anthropicApiKey, anthropicModel, openaiApiKey, openaiModel, openaiBaseURL
        case openaiReasoningEffort, sttEngine, whisperModel, language, useLLM, useScreenshot
        case minWordsForLLM, dictionary, appStyles, privateApps, hotkey, rightOptionKey
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Config()
        llmProvider = try c.decodeIfPresent(LLMProvider.self, forKey: .llmProvider) ?? d.llmProvider
        anthropicApiKey = try c.decodeIfPresent(String.self, forKey: .anthropicApiKey)
        anthropicModel = try c.decodeIfPresent(String.self, forKey: .anthropicModel) ?? d.anthropicModel
        openaiApiKey = try c.decodeIfPresent(String.self, forKey: .openaiApiKey)
        openaiModel = try c.decodeIfPresent(String.self, forKey: .openaiModel) ?? d.openaiModel
        openaiBaseURL = try c.decodeIfPresent(String.self, forKey: .openaiBaseURL) ?? d.openaiBaseURL
        openaiReasoningEffort = try c.decodeIfPresent(String.self, forKey: .openaiReasoningEffort)
        sttEngine = try c.decodeIfPresent(SpeechEngineKind.self, forKey: .sttEngine) ?? d.sttEngine
        whisperModel = try c.decodeIfPresent(String.self, forKey: .whisperModel) ?? d.whisperModel
        language = try c.decodeIfPresent(String.self, forKey: .language)
        useLLM = try c.decodeIfPresent(Bool.self, forKey: .useLLM) ?? d.useLLM
        useScreenshot = try c.decodeIfPresent(Bool.self, forKey: .useScreenshot) ?? d.useScreenshot
        minWordsForLLM = try c.decodeIfPresent(Int.self, forKey: .minWordsForLLM) ?? d.minWordsForLLM
        dictionary = try c.decodeIfPresent([String].self, forKey: .dictionary) ?? d.dictionary
        appStyles = try c.decodeIfPresent([String: String].self, forKey: .appStyles) ?? d.appStyles
        privateApps = try c.decodeIfPresent([String].self, forKey: .privateApps) ?? d.privateApps
        // A missing key gets the default; an explicit null turns the shortcut off.
        hotkey = c.contains(.hotkey) ? try c.decodeIfPresent(String.self, forKey: .hotkey) : d.hotkey
        rightOptionKey = try c.decodeIfPresent(Bool.self, forKey: .rightOptionKey) ?? d.rightOptionKey
    }

    /// Writes null for unset optionals so every setting shows up in config.json.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(llmProvider, forKey: .llmProvider)
        try c.encode(anthropicApiKey, forKey: .anthropicApiKey)
        try c.encode(anthropicModel, forKey: .anthropicModel)
        try c.encode(openaiApiKey, forKey: .openaiApiKey)
        try c.encode(openaiModel, forKey: .openaiModel)
        try c.encode(openaiBaseURL, forKey: .openaiBaseURL)
        try c.encode(openaiReasoningEffort, forKey: .openaiReasoningEffort)
        try c.encode(sttEngine, forKey: .sttEngine)
        try c.encode(whisperModel, forKey: .whisperModel)
        try c.encode(language, forKey: .language)
        try c.encode(useLLM, forKey: .useLLM)
        try c.encode(useScreenshot, forKey: .useScreenshot)
        try c.encode(minWordsForLLM, forKey: .minWordsForLLM)
        try c.encode(dictionary, forKey: .dictionary)
        try c.encode(appStyles, forKey: .appStyles)
        try c.encode(privateApps, forKey: .privateApps)
        try c.encode(hotkey, forKey: .hotkey)
        try c.encode(rightOptionKey, forKey: .rightOptionKey)
    }

    var anthropicKey: String? { key(anthropicApiKey, env: "ANTHROPIC_API_KEY") }
    var openaiKey: String? { key(openaiApiKey, env: "OPENAI_API_KEY") }

    var hasLLMKey: Bool {
        switch llmProvider {
        case .anthropic: return anthropicKey != nil
        case .openai: return openaiKey != nil
        }
    }

    private func key(_ value: String?, env: String) -> String? {
        let key = value ?? ProcessInfo.processInfo.environment[env]
        return key?.isEmpty == false ? key : nil
    }

    static let directory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/voice-dictate")
    static let file = directory.appendingPathComponent("config.json")

    static func load() -> Config {
        guard let data = try? Data(contentsOf: file) else {
            let config = Config()
            config.save()
            return config
        }
        do {
            let config = try JSONDecoder().decode(Config.self, from: data)
            // Adds settings introduced after the file was written, so they can be edited.
            config.save()
            return config
        } catch {
            Log.info("bad config.json, using defaults: \(error)")
            return Config()
        }
    }

    func save() {
        try? FileManager.default.createDirectory(at: Config.directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(self) {
            try? data.write(to: Config.file)
            // The file may hold API keys.
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Config.file.path)
        }
    }
}
