import Foundation

struct LivePreview {
    /// The start of the message as the LLM cleaned it up.
    var cleaned: String
    /// Words said after the last cleanup, as the speech model heard them.
    var raw: String
}

/// While the user speaks, sends the whole message so far to the LLM again and again, so the preview shows cleaned
/// text and later words can fix earlier ones. A new call starts after `newWordsPerCall` new words or at a pause,
/// never on punctuation, which the speech model often leaves out.
/// A call at a pause treats the message as finished: if the user stops there, its result is the final text.
actor LiveCleanup {
    private static let newWordsPerCall = 12
    /// No new words for this long counts as a pause.
    private static let pause: TimeInterval = 0.7

    private struct Request {
        let id: Int
        let transcript: String
        let finished: Bool
        let task: Task<String?, Never>
    }

    private struct Result {
        let requestId: Int
        let wordCount: Int
        let cleaned: String
    }

    private let cleaner: TextCleaner
    private let context: DictationContext
    private let dictionary: [String]
    private let appStyle: String?
    private let minWords: Int
    private var requests: [Request] = []
    private var latest: Result?
    private var requestedWordCount = 0
    private var lastWordCount = 0
    private var lastNewWord = Date()
    private var stopped = false

    /// nil when there is nothing to clean live: LLM off or without a key, a private app, or rewrite mode
    /// (a selection is rewritten as a whole once the instruction is complete).
    static func make(_ config: Config, context: DictationContext?) -> LiveCleanup? {
        guard config.useLLM, let context, context.selectedText == nil, let cleaner = TextCleaners.make(config) else { return nil }
        return LiveCleanup(cleaner: cleaner, context: context, dictionary: config.dictionary,
                           appStyle: config.appStyles[context.bundleId], minWords: config.minWordsForLLM)
    }

    private init(cleaner: TextCleaner, context: DictationContext, dictionary: [String], appStyle: String?, minWords: Int) {
        self.cleaner = cleaner
        self.context = context
        self.dictionary = dictionary
        self.appStyle = appStyle
        self.minWords = minWords
    }

    /// Called with the whole transcript so far, several times a second.
    func preview(of transcript: String) -> LivePreview {
        let words = Self.words(transcript)
        if words.count != lastWordCount {
            lastWordCount = words.count
            lastNewWord = Date()
        }
        // The speech model re-reads the whole recording each time and may come back with fewer words.
        requestedWordCount = min(requestedWordCount, words.count)
        if !stopped { requestIfDue(words) }

        let cleanedWordCount = min(latest?.wordCount ?? 0, words.count)
        return LivePreview(cleaned: latest?.cleaned ?? "", raw: words[cleanedWordCount...].joined(separator: " "))
    }

    /// Cancels open requests and starts no new ones, except a finished-message request for exactly
    /// `finalTranscript`, which the paste can still use. Returns how many LLM calls were made.
    func stop(keeping finalTranscript: String) -> Int {
        stopped = true
        let kept = finishedRequest(for: finalTranscript)?.id
        requests.filter { $0.id != kept }.forEach { $0.task.cancel() }
        return requests.count
    }

    /// The cleanup of the whole final message when a call at a pause already covered exactly these words;
    /// nil when it didn't or the call failed.
    func finalCleanup(for finalTranscript: String) async -> String? {
        guard let request = finishedRequest(for: finalTranscript) else { return nil }
        return await request.task.value
    }

    private func finishedRequest(for transcript: String) -> Request? {
        let joined = Self.words(transcript).joined(separator: " ")
        return requests.last { $0.finished && $0.transcript == joined }
    }

    private func requestIfDue(_ words: [String]) {
        let newWords = words.count - requestedWordCount
        if newWords >= Self.newWordsPerCall {
            request(words, finished: false)
        } else if newWords > 0 && words.count >= minWords && Date().timeIntervalSince(lastNewWord) >= Self.pause {
            request(words, finished: true)
        }
    }

    private func request(_ words: [String], finished: Bool) {
        requestedWordCount = words.count
        let id = requests.count
        let transcript = words.joined(separator: " ")
        var context = self.context
        if !finished { context.screenshotJPEG = nil }
        let cleanupRequest = CleanupRequest(transcript: transcript, context: context, dictionary: dictionary,
                                            appStyle: appStyle, unfinished: !finished)
        let cleaner = self.cleaner
        let wordCount = words.count
        let task = Task<String?, Never> {
            guard let cleaned = try? await cleaner.clean(cleanupRequest) else { return nil }
            let trimmed = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
            self.store(Result(requestId: id, wordCount: wordCount, cleaned: trimmed))
            return trimmed
        }
        requests.append(Request(id: id, transcript: transcript, finished: finished, task: task))
    }

    /// Calls can finish out of order; an older result never replaces a newer one.
    private func store(_ result: Result) {
        guard result.requestId > latest?.requestId ?? -1 else { return }
        latest = result
    }

    private static func words(_ text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).map(String.init)
    }
}
