# VoiceDictate

Local push-to-talk dictation for macOS. Hold **right ⌥ (Option)** or **⌃⌥⌘D**, speak, release: the text is pasted at your cursor. While you speak, a small window next to the cursor shows the words live; the final, cleaned-up text replaces them on release.

- Speech-to-text runs on this Mac: [Parakeet TDT 0.6B v3](https://github.com/FluidInference/FluidAudio) by default (~0.1 s per pass on an M1 Pro, 25 European languages incl. Polish), or Whisper large-v3 turbo via [WhisperKit](https://github.com/argmaxinc/WhisperKit) (~2 s per pass, takes the dictionary as a prompt).
- Optional cleanup with an LLM, OpenAI (`gpt-6-luna`, default) or Claude (`claude-haiku-5-5`): removes filler words, fixes punctuation, names and identifiers, using what you are looking at as context.

## Build and run

Setting it up on a new Mac with an AI coding agent: point it at [INSTALL.md](INSTALL.md).

```bash
./scripts/create-signing-cert.sh   # once per Mac, keeps the Accessibility permission across rebuilds
./scripts/build-app.sh
open build/VoiceDictate.app
```

On first start:
1. Allow **Microphone**.
2. Allow **Accessibility** (System Settings → Privacy & Security → Accessibility). Needed for the hotkey, reading the focused field and pasting. Then menu → Restart: macOS applies the grant only to a new process.
3. Wait for the model to download and compile (Parakeet ~600 MB, Whisper ~1.5 GB). The menu bar icon changes from ⏳ to 🎤.

macOS binds Accessibility to the app's signature. `build-app.sh` signs with a local self-signed certificate named "VoiceDictate Local" when it is in the login keychain, so the grant survives rebuilds; without it the app is signed ad hoc and has to be re-added after each build. `SIGN_IDENTITY` overrides the choice.

## Dictation keys

- **Right ⌥**: hold to talk.
- **Shortcut** (`hotkey`, default `⌃⌥⌘D`): hold to talk, or tap once to start and tap again to stop. The app takes the key press, so it doesn't reach the focused app.

To dictate from a mouse button (e.g. Logitech MX Master in Logi Options+): assign the button a keyboard shortcut and press the same shortcut as `hotkey`. If the mouse software sends the shortcut as one instant press even while the button is held, the tap mode applies: click to start, click again to stop.

## LLM cleanup

Pick the provider with `llmProvider` (`"openai"` or `"anthropic"`) and put its key in `~/.config/voice-dictate/config.json` (`openaiApiKey` / `anthropicApiKey`; the file is chmod 600), or start the app with `OPENAI_API_KEY` / `ANTHROPIC_API_KEY` set. Without a key, or when the API call fails, the raw transcript is pasted.

`openaiBaseURL` points the OpenAI provider at any Chat Completions compatible server, e.g. Ollama (`http://localhost:11434/v1`, any non-empty key) for fully local cleanup.

What goes to the API per dictation: the transcript, the app name, window title, up to 3000 characters before the cursor, the selected text and, only if you turn it on, a screenshot of the front window. Apps listed in `privateApps` send nothing; their dictations are pasted raw.

Utterances shorter than `minWordsForLLM` words skip the LLM, so they appear instantly.

**While you speak** the whole message so far goes to the LLM again after every 12 new words and at each pause (0.7 s without new words), so the preview shows cleaned text and later words can fix earlier ones. Cleaned text is shown normally, words not cleaned yet are dimmed. If you release right after a pause, the cleanup made at that pause is pasted without another call; otherwise the whole message is cleaned once more.

**Rewrite mode:** select text, hold ⌥ and say e.g. "make this shorter" or "przetłumacz na angielski". The selection is replaced with the rewritten text.

## Config

`~/.config/voice-dictate/config.json` (menu → Open config…, then Reload config):

```json
{
  "llmProvider": "openai",
  "openaiApiKey": null,
  "openaiModel": "gpt-6-luna",
  "openaiBaseURL": "https://api.openai.com/v1",
  "openaiReasoningEffort": null,
  "anthropicApiKey": null,
  "anthropicModel": "claude-haiku-5-5",
  "sttEngine": "parakeet",
  "whisperModel": "large-v3-v20240930_turbo",
  "language": null,
  "useLLM": true,
  "useScreenshot": false,
  "minWordsForLLM": 4,
  "dictionary": ["Kubernetes", "PostgreSQL", "WhisperKit"],
  "appStyles": {
    "com.tinyspeck.slackmacgap": "Casual chat message. No greeting, no sign-off.",
    "com.apple.mail": "Polite email prose.",
    "com.jetbrains.intellij": "Code comments and identifiers, Java style."
  },
  "privateApps": ["com.1password.1password", "com.apple.keychainaccess", "com.apple.Passwords"],
  "hotkey": "⌃⌥⌘D",
  "rightOptionKey": true
}
```

- `language`: `null` auto-detects each utterance; `"en"` or `"pl"` forces one (slightly faster and more accurate).
- `sttEngine`: `"parakeet"` (fast, live preview) or `"whisper"`. Changing it restarts the app on Reload config.
- `dictionary`: words to spell right. Passed to the LLM as a glossary, and to Whisper as a prompt (Parakeet takes none).
- `hotkey`: modifiers `⌃ ⌥ ⌘ ⇧` plus a letter, digit, `F1`-`F20` or `Space`, e.g. `"⌃⌥⌘D"` or `"F18"`; `null` turns it off. If another app already has the shortcut, the log says "taken by another app".
- `rightOptionKey`: `false` turns off right ⌥.
- `whisperModel`: any [WhisperKit model](https://huggingface.co/argmaxinc/whisperkit-coreml), e.g. `small` for a faster, weaker one.

Find an app's bundle id: `osascript -e 'id of app "Slack"'`.

## Testing without the UI

```bash
swift build
.build/debug/VoiceDictate --transcribe sample.wav
```

Prints the raw transcript and, with an API key, the cleaned text, with timings.

`--clean "<transcript>" [--unfinished]` runs only the LLM cleanup on a given text, for trying prompt changes; `--unfinished` cleans it as a message still being spoken.

`--bench <file> [parakeet|whisper]` loads the model once and times six transcriptions, as the running app sees them.

Log: `~/Library/Logs/VoiceDictate.log` (timings of each dictation).
