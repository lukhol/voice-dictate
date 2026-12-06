import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private enum State { case loading, idle, recording, working, error(String) }

    private var config = Config.load()
    private var statusItem: NSStatusItem!
    private let statusLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let lastItem = NSMenuItem(title: "Copy last raw transcript", action: #selector(copyLastRaw), keyEquivalent: "")
    private var llmItem: NSMenuItem!
    private var screenshotItem: NSMenuItem!

    private let recorder = AudioRecorder()
    private lazy var engine: SpeechEngine = SpeechEngines.make(config)
    private let overlay = Overlay()
    private var previewTask: Task<Void, Never>?
    private lazy var hotkey = HotkeyMonitor(onPress: { [weak self] in self?.startRecording() },
                                            onRelease: { [weak self] in self?.stopRecording() })
    private var pendingContext: Task<DictationContext?, Never>?
    private var lastRaw: String?
    private var busy = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        trusted = ContextReader.isTrusted(prompt: true)
        setUpMenu()
        set(.loading)
        Log.info("started, accessibility trusted: \(trusted)")
        hotkey.start()
        watchAccessibility()
        Task {
            guard await AudioRecorder.requestPermission() else {
                await MainActor.run { self.set(.error("Microphone access denied")) }
                return
            }
            do {
                try await engine.load()
                Log.info("speech model loaded")
                await MainActor.run { self.set(.idle) }
            } catch {
                await MainActor.run { self.set(.error("Model: \(error.localizedDescription)")) }
            }
        }
    }

    private var trusted = false

    /// macOS gives no callback when the user grants Accessibility; without it the hotkey sees no events.
    private func watchAccessibility() {
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard let self else { return }
            let now = ContextReader.isTrusted(prompt: false)
            guard now != self.trusted else { return }
            self.trusted = now
            Log.info("accessibility trusted: \(now)")
            if now { self.hotkey.restart() }
            self.set(self.currentState)
        }
    }

    private func startRecording() {
        Log.info("hotkey down")
        guard !busy else { return }
        guard let app = ContextReader.frontmostApp() else { return }
        do {
            try recorder.start()
        } catch {
            set(.error("Mic: \(error.localizedDescription)"))
            return
        }
        set(.recording)
        overlay.show(caret: ContextReader.caretRect(app: app))
        // Read context now: after the paste the selection and field text are gone.
        let config = self.config
        let isPrivate = config.privateApps.contains(app.bundleIdentifier ?? "")
        pendingContext = Task { @MainActor in
            guard !isPrivate else { return nil }
            var context = ContextReader.read(app: app)
            if config.useScreenshot {
                context.screenshotJPEG = await ScreenCapture.frontWindowJPEG(pid: app.processIdentifier)
            }
            return context
        }
        previewTask = Task { [weak self] in await self?.preview(config) }
    }

    /// Re-transcribes the growing recording so the words show up while the user speaks.
    private func preview(_ config: Config) async {
        await engine.beginRecording()
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 350_000_000)
            let samples = recorder.snapshot()
            guard !Task.isCancelled, samples.count > 16_000 / 2 else { continue }
            guard let text = try? await engine.transcribe(samples, language: config.language, dictionary: config.dictionary),
                  !Task.isCancelled, !text.isEmpty
            else { continue }
            await MainActor.run { self.overlay.update(text) }
        }
    }

    private func stopRecording() {
        Log.info("hotkey up")
        guard case .recording = currentState else { return }
        let samples = recorder.stop()
        previewTask?.cancel()
        previewTask = nil
        let contextTask = pendingContext
        pendingContext = nil
        // Under ~0.3 s is an accidental key tap, not speech.
        guard samples.count > 16_000 * 3 / 10 else {
            overlay.hide()
            set(.idle)
            return
        }
        busy = true
        set(.working)
        Task {
            let started = Date()
            let text = await process(samples, context: await contextTask?.value)
            await MainActor.run {
                self.overlay.hide()
                if let text, !text.isEmpty {
                    Log.info(String(format: "pasting %d chars, %.2fs after key up", text.count, Date().timeIntervalSince(started)))
                    Paster.paste(text)
                }
                self.busy = false
                if case .working = self.currentState { self.set(.idle) }
            }
        }
    }

    private func process(_ samples: [Float], context: DictationContext?) async -> String? {
        let config = self.config
        let raw: String
        let started = Date()
        do {
            raw = try await engine.transcribe(samples, language: config.language, dictionary: config.dictionary)
        } catch {
            await MainActor.run { self.set(.error("STT: \(error.localizedDescription)")) }
            return nil
        }
        Log.info(String(format: "transcribed %.1fs of audio in %.2fs", Double(samples.count) / 16_000, Date().timeIntervalSince(started)))
        await MainActor.run { self.lastRaw = raw }
        guard let context, config.useLLM, let cleaner = TextCleaners.make(config),
              raw.split(separator: " ").count >= config.minWordsForLLM || context.selectedText != nil
        else { return raw }
        await MainActor.run { self.overlay.update(raw + "  ✎", secondary: true) }
        do {
            let cleanStarted = Date()
            let cleaned = try await cleaner.clean(CleanupRequest(transcript: raw, context: context, dictionary: config.dictionary,
                                                                 appStyle: config.appStyles[context.bundleId]))
            Log.info(String(format: "cleaned up in %.2fs", Date().timeIntervalSince(cleanStarted)))
            return cleaned
        } catch {
            Log.info("cleanup failed, pasting raw text: \(error)")
            return raw
        }
    }

    private var currentState: State = .loading

    private func set(_ state: State) {
        currentState = state
        let (symbol, text): (String, String) = {
            switch state {
            case .loading: return ("hourglass", "Loading speech model… (the first run downloads it)")
            case .idle: return ("mic", "Ready - hold right ⌥ to dictate")
            case .recording: return ("mic.fill", "Recording…")
            case .working: return ("ellipsis.circle", "Transcribing…")
            case .error(let message): return ("exclamationmark.triangle", message)
            }
        }()
        statusItem.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: text)
        statusItem.button?.contentTintColor = { if case .recording = state { return .systemRed }; return nil }()
        statusLine.title = trusted ? text : "⚠️ Grant Accessibility in System Settings, then Restart"
        if case .error = state { Log.info("error: \(text)") }
    }

    private func setUpMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.addItem(statusLine)
        menu.addItem(.separator())
        llmItem = item("Clean up with LLM", #selector(toggleLLM))
        screenshotItem = item("Send screenshot as context", #selector(toggleScreenshot))
        menu.addItem(llmItem)
        menu.addItem(screenshotItem)
        menu.addItem(.separator())
        lastItem.target = self
        menu.addItem(lastItem)
        menu.addItem(item("Open config…", #selector(openConfig)))
        menu.addItem(item("Reload config", #selector(reloadConfig)))
        menu.addItem(item("Restart", #selector(restart)))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu
        refreshToggles()
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    private func refreshToggles() {
        llmItem.state = config.useLLM ? .on : .off
        let provider = config.llmProvider == .openai ? config.openaiModel : config.anthropicModel
        llmItem.title = "Clean up with \(provider)" + (config.hasLLMKey ? "" : " (no API key)")
        screenshotItem.state = config.useScreenshot ? .on : .off
    }

    @objc private func toggleLLM() {
        config.useLLM.toggle()
        config.save()
        refreshToggles()
    }

    @objc private func toggleScreenshot() {
        config.useScreenshot.toggle()
        config.save()
        refreshToggles()
    }

    @objc private func openConfig() {
        config.save()
        NSWorkspace.shared.open(Config.file)
    }

    @objc private func reloadConfig() {
        let engineBefore = config.sttEngine
        let whisperBefore = config.whisperModel
        config = Config.load()
        refreshToggles()
        if config.sttEngine != engineBefore || config.whisperModel != whisperBefore { restart() }
    }

    /// macOS often applies a new Accessibility grant only to a freshly started process.
    @objc private func restart() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 0.5; open \"$0\"", Bundle.main.bundlePath]
        try? task.run()
        NSApp.terminate(nil)
    }

    @objc private func copyLastRaw() {
        guard let lastRaw else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lastRaw, forType: .string)
    }
}
