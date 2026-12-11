import AppKit
import WhisperKit

/// `VoiceDictate --transcribe <audio file>` runs the pipeline without the UI, for checking models and prompts.
private func runCommandLine(_ path: String) -> Never {
    let config = Config.load()
    let done = DispatchSemaphore(value: 0)
    Task {
        do {
            let samples = try AudioProcessor.loadAudioAsFloatArray(fromPath: path)
            let start = Date()
            let raw = try await SpeechEngines.make(config)
                .transcribe(samples, language: config.language, dictionary: config.dictionary)
            print("raw (\(String(format: "%.1f", Date().timeIntervalSince(start)))s): \(raw)")
            if let cleaner = TextCleaners.make(config) {
                let context = DictationContext(appName: "Terminal", bundleId: "com.apple.Terminal")
                let cleanStart = Date()
                let cleaned = try await cleaner.clean(CleanupRequest(transcript: raw, context: context,
                                                                     dictionary: config.dictionary, appStyle: nil))
                print("clean (\(String(format: "%.1f", Date().timeIntervalSince(cleanStart)))s): \(cleaned)")
            }
        } catch {
            print("error: \(error)")
        }
        done.signal()
    }
    done.wait()
    exit(0)
}

/// `VoiceDictate --bench <audio file> [parakeet|whisper]` times transcription with the model already loaded, as in the app.
private func runBenchmark(_ path: String, engine: String?) -> Never {
    var config = Config.load()
    if let kind = engine.flatMap(SpeechEngineKind.init(rawValue:)) { config.sttEngine = kind }
    let done = DispatchSemaphore(value: 0)
    Task {
        do {
            let samples = try AudioProcessor.loadAudioAsFloatArray(fromPath: path)
            let transcriber = SpeechEngines.make(config)
            var start = Date()
            try await transcriber.load()
            print(String(format: "load: %.2fs", Date().timeIntervalSince(start)))
            for language in [nil, "en"] as [String?] {
                await transcriber.beginRecording()
                for _ in 0..<3 {
                    start = Date()
                    let text = try await transcriber.transcribe(samples, language: language, dictionary: [])
                    print(String(format: "%@: %.2fs  %@", language ?? "auto", Date().timeIntervalSince(start), text))
                }
            }
        } catch {
            print("error: \(error)")
        }
        done.signal()
    }
    done.wait()
    exit(0)
}

/// `VoiceDictate --clean "<transcript>" [--unfinished]` runs only the LLM cleanup, for comparing prompts.
private func runCleanup(_ transcript: String, unfinished: Bool) -> Never {
    let config = Config.load()
    guard let cleaner = TextCleaners.make(config) else {
        print("error: no API key for \(config.llmProvider)")
        exit(1)
    }
    let done = DispatchSemaphore(value: 0)
    Task {
        do {
            let context = DictationContext(appName: "Terminal", bundleId: "com.apple.Terminal")
            let start = Date()
            let cleaned = try await cleaner.clean(CleanupRequest(transcript: transcript, context: context, dictionary: config.dictionary,
                                                                 appStyle: nil, unfinished: unfinished))
            print("clean (\(String(format: "%.1f", Date().timeIntervalSince(start)))s): \(cleaned)")
        } catch {
            print("error: \(error)")
        }
        done.signal()
    }
    done.wait()
    exit(0)
}

let arguments = CommandLine.arguments
if arguments.count >= 3, arguments[1] == "--clean" {
    runCleanup(arguments[2], unfinished: arguments.dropFirst(3).contains("--unfinished"))
}
if arguments.count >= 3, arguments[1] == "--bench" {
    runBenchmark(arguments[2], engine: arguments.count > 3 ? arguments[3] : nil)
}
if arguments.count == 3, arguments[1] == "--transcribe" {
    runCommandLine(arguments[2])
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
