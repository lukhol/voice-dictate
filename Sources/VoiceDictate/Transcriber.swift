import FluidAudio
import Foundation
import WhisperKit

enum SpeechEngineKind: String, Codable {
    case parakeet, whisper
}

/// Local speech-to-text. The same recording is transcribed many times while it grows (live preview),
/// then once more when the key is released.
protocol SpeechEngine: Actor {
    func load() async throws
    /// Called when a new recording starts, so per-recording caches don't leak between dictations.
    func beginRecording()
    func transcribe(_ samples: [Float], language: String?, dictionary: [String]) async throws -> String
}

enum SpeechEngines {
    static func make(_ config: Config) -> SpeechEngine {
        switch config.sttEngine {
        case .parakeet: return ParakeetEngine()
        case .whisper: return WhisperEngine(modelName: config.whisperModel)
        }
    }
}

/// Parakeet TDT 0.6B v3 via FluidAudio: 25 European languages, many times faster than Whisper,
/// which is what makes a live preview possible.
actor ParakeetEngine: SpeechEngine {
    private var manager: AsrManager?
    private var reuse = BatchWindowReuseContext()

    func load() async throws {
        guard manager == nil else { return }
        let models = try await AsrModels.downloadAndLoad(version: .v3)
        let manager = AsrManager()
        try await manager.loadModels(models)
        self.manager = manager
    }

    func beginRecording() {
        reuse = BatchWindowReuseContext()
    }

    func transcribe(_ samples: [Float], language: String?, dictionary: [String]) async throws -> String {
        try await load()
        guard let manager else { return "" }
        var state = TdtDecoderState.make()
        let hint = language.flatMap { ParakeetLanguage(rawValue: $0) }
        let result = try await manager.transcribe(samples, decoderState: &state, language: hint, reuse: reuse)
        return result.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Whisper via WhisperKit. Slower (about 2 s per pass on an M1 Pro, since it always decodes a 30 s window),
/// but takes the dictionary as a prompt.
actor WhisperEngine: SpeechEngine {
    private var pipe: WhisperKit?
    private let modelName: String

    init(modelName: String) {
        self.modelName = modelName
    }

    func load() async throws {
        guard pipe == nil else { return }
        pipe = try await WhisperKit(WhisperKitConfig(model: modelName, verbose: false, prewarm: true, load: true, download: true))
    }

    func beginRecording() {}

    func transcribe(_ samples: [Float], language: String?, dictionary: [String]) async throws -> String {
        try await load()
        guard let pipe else { return "" }
        var options = DecodingOptions(
            task: .transcribe,
            language: language,
            temperature: 0,
            usePrefillPrompt: language != nil,
            detectLanguage: language == nil,
            skipSpecialTokens: true,
            withoutTimestamps: true
        )
        options.promptTokens = promptTokens(for: dictionary, pipe: pipe)
        let results = try await pipe.transcribe(audioArray: samples, decodeOptions: options)
        return results.map(\.text).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Whisper spells rare words (product and class names) correctly much more often when they appear in the prompt.
    private func promptTokens(for dictionary: [String], pipe: WhisperKit) -> [Int]? {
        guard !dictionary.isEmpty, let tokenizer = pipe.tokenizer else { return nil }
        let text = " " + dictionary.joined(separator: ", ")
        return tokenizer.encode(text: text).filter { $0 < tokenizer.specialTokens.specialTokenBegin }
    }
}
