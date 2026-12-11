import Foundation

/// Turns a raw transcript into the text the user meant.
protocol TextCleaner {
    func clean(_ request: CleanupRequest) async throws -> String
}

struct CleanupRequest {
    var transcript: String
    var context: DictationContext
    var dictionary: [String]
    var appStyle: String?
    /// The user is still speaking, so the transcript may stop mid-sentence.
    var unfinished = false
}

enum TextCleaners {
    /// nil when the chosen provider has no API key: dictation then pastes the raw transcript.
    static func make(_ config: Config) -> TextCleaner? {
        switch config.llmProvider {
        case .anthropic:
            return config.anthropicKey.map { AnthropicCleaner(apiKey: $0, model: config.anthropicModel) }
        case .openai:
            return config.openaiKey.map {
                OpenAICleaner(apiKey: $0, model: config.openaiModel, baseURL: config.openaiBaseURL,
                              reasoningEffort: config.openaiReasoningEffort)
            }
        }
    }
}

enum CleanupPrompt {
    // Kept constant so the prompt prefix can be cached; everything that varies goes in the user message.
    static let system = """
    You clean up dictated text. The user spoke; a speech-to-text model wrote <transcript>. \
    Return only the text the user meant to type, ready to be pasted at their cursor. No preamble, no quotes, no comments.

    Rules:
    - Remove filler words and false starts (um, uh, yyy, eee, no więc, like, you know).
    - Apply spoken corrections and drop the correction words: "on Monday, no, Tuesday" -> "on Tuesday". \
    Corrections also start with "I mean", "sorry", "scratch that", "actually", "znaczy", "to znaczy", "nie, czekaj".
    - Speech-to-text often confuses words that sound alike, splits or joins words, and mangles names and \
    technical terms. Use the whole transcript, including words that come later, plus the context and <dictionary>, \
    to pick the word the user meant. Change a word only when the rest makes the intended one clear; when unsure, keep it.
    - Fix punctuation and capitalization. Write numbers, times and dates the usual way ("four thirty pm" -> "4:30 pm").
    - Keep the user's language. English stays English, Polish stays Polish, mixed stays mixed. Never translate \
    unless the user explicitly asks in the transcript.
    - Keep the meaning and the user's wording. Do not add content, do not answer questions in the transcript, \
    do not make it more formal than the app style asks.
    - If <selected_text> is present and the transcript is an instruction about it ("make this shorter", \
    "translate to English", "popraw to"), return the rewritten selected text instead.
    - In code editors and terminals, write identifiers in the code's own style (camelCase, snake_case) when \
    the user clearly dictates one.
    - Format lists or line breaks only when the user clearly dictates them.
    - If <unfinished/> is present, the user is still speaking and the transcript may stop mid-sentence: \
    do not end it with a period, do not guess the rest, keep the last words as they are.

    Examples:
    <transcript>so um deploy it to cube, I mean Kubernetes, on friday</transcript>
    Deploy it to Kubernetes on Friday.

    <transcript>add a retry to the upload, scratch that, add a timeout to the upload</transcript>
    Add a timeout to the upload.

    <transcript>we need to fix the pars er before we ship the new parser</transcript>
    We need to fix the parser before we ship the new parser.

    <unfinished/>
    <transcript>so we should move the yyy the cron job to</transcript>
    So we should move the cron job to
    """

    static func user(_ request: CleanupRequest) -> String {
        let context = request.context
        var parts = ["<app>\(context.appName) (\(context.bundleId))</app>"]
        if let title = context.windowTitle { parts.append("<window_title>\(title)</window_title>") }
        if let style = request.appStyle { parts.append("<app_style>\(style)</app_style>") }
        if !request.dictionary.isEmpty { parts.append("<dictionary>\(request.dictionary.joined(separator: ", "))</dictionary>") }
        if let field = context.fieldText { parts.append("<text_before_cursor>\(field)</text_before_cursor>") }
        if let selected = context.selectedText { parts.append("<selected_text>\(selected)</selected_text>") }
        if context.screenshotJPEG != nil { parts.append("The image is the user's current window.") }
        if request.unfinished { parts.append("<unfinished/>") }
        parts.append("<transcript>\(request.transcript)</transcript>")
        return parts.joined(separator: "\n")
    }
}

enum HTTP {
    static func postJSON(_ url: URL, headers: [String: String], body: [String: Any]) async throws -> [String: Any] {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            throw NSError(domain: "VoiceDictate", code: status,
                          userInfo: [NSLocalizedDescriptionKey: "\(url.host ?? "") \(status): \(String(decoding: data, as: UTF8.self).prefix(300))"])
        }
        return try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
    }

    static func nonEmpty(_ text: String?) -> String? {
        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }
}

struct AnthropicCleaner: TextCleaner {
    let apiKey: String
    let model: String

    private static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!

    func clean(_ request: CleanupRequest) async throws -> String {
        var content: [[String: Any]] = []
        if let jpeg = request.context.screenshotJPEG {
            content.append([
                "type": "image",
                "source": ["type": "base64", "media_type": "image/jpeg", "data": jpeg.base64EncodedString()],
            ])
        }
        content.append(["type": "text", "text": CleanupPrompt.user(request)])
        let body: [String: Any] = [
            "model": model,
            "max_tokens": 4096,
            // Latency matters more than depth for cleanup; thinking off is allowed on Haiku 5.5 at low effort.
            "thinking": ["type": "disabled"],
            "output_config": ["effort": "low"],
            "system": [["type": "text", "text": CleanupPrompt.system, "cache_control": ["type": "ephemeral"]]],
            "messages": [["role": "user", "content": content]],
        ]
        let json = try await HTTP.postJSON(Self.endpoint,
                                           headers: ["x-api-key": apiKey, "anthropic-version": "2026-10-21"],
                                           body: body)
        if json["stop_reason"] as? String == "refusal" { return request.transcript }
        let blocks = json["content"] as? [[String: Any]] ?? []
        let text = blocks.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined()
        return HTTP.nonEmpty(text) ?? request.transcript
    }
}

/// OpenAI Chat Completions. Any compatible server works through `openaiBaseURL` (e.g. Ollama: http://localhost:11434/v1).
struct OpenAICleaner: TextCleaner {
    let apiKey: String
    let model: String
    let baseURL: String
    let reasoningEffort: String?

    func clean(_ request: CleanupRequest) async throws -> String {
        var content: [[String: Any]] = [["type": "text", "text": CleanupPrompt.user(request)]]
        if let jpeg = request.context.screenshotJPEG {
            content.append([
                "type": "image_url",
                "image_url": ["url": "data:image/jpeg;base64,\(jpeg.base64EncodedString())"],
            ])
        }
        var body: [String: Any] = [
            "model": model,
            "messages": [
                ["role": "system", "content": CleanupPrompt.system],
                ["role": "user", "content": content],
            ],
        ]
        if let reasoningEffort { body["reasoning_effort"] = reasoningEffort }
        let url = URL(string: baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/chat/completions")!
        let json = try await HTTP.postJSON(url, headers: ["Authorization": "Bearer \(apiKey)"], body: body)
        let message = (json["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any]
        if message?["refusal"] is String { return request.transcript }
        return HTTP.nonEmpty(message?["content"] as? String) ?? request.transcript
    }
}
