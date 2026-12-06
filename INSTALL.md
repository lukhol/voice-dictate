# Installing VoiceDictate (instructions for an AI coding agent)

You are setting up VoiceDictate on the user's Mac. Run the steps in order, check each result, and stop to ask the user where a step says the user must act. Answer the user in the language they write in.

## 0. Check the machine

```bash
uname -m            # must be arm64 (Apple Silicon); the speech models need the Neural Engine
sw_vers -productVersion   # must be 14.0 or later
swift --version     # Swift 5.10 or later
```

No Swift: ask the user to install the Xcode Command Line Tools (`xcode-select --install`, it opens a system dialog) or Xcode, then continue.

## 1. Get the code

If you are not already inside the repository:

```bash
git clone <this repository's URL> ~/repositories/voice-dictate
cd ~/repositories/voice-dictate
```

## 2. Signing certificate (once per Mac)

```bash
./scripts/create-signing-cert.sh
```

Creates the self-signed certificate "VoiceDictate Local" in the login keychain. Tell the user before you run it: it adds an item to their keychain. Without it the app still works, but macOS forgets the Accessibility permission after every rebuild.

## 3. Build

```bash
./scripts/build-app.sh
```

The first build downloads Swift packages and takes a few minutes. Expected last line: `Built build/VoiceDictate.app`. Check the signature:

```bash
codesign -d -r- build/VoiceDictate.app 2>&1 | tail -1   # expect: certificate leaf = H"..."
```

## 4. Start it

```bash
open build/VoiceDictate.app
```

A microphone icon appears in the menu bar. The first start downloads the Parakeet speech model (~600 MB from HuggingFace) and compiles it; until then the icon is an hourglass. Progress and errors go to `~/Library/Logs/VoiceDictate.log`.

## 5. Permissions (the user must do this)

You cannot grant these. Ask the user to:

1. Allow **Microphone** when macOS asks.
2. Open System Settings → Privacy & Security → **Accessibility**, click "+", add `build/VoiceDictate.app` (full path) and turn it on. You may open the pane for them: `open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"`.
3. Click **Restart** in the app's menu.

Then check the log:

```bash
tail -5 ~/Library/Logs/VoiceDictate.log   # expect: accessibility trusted: true
```

Still `false`: an old VoiceDictate entry may be on the list. Ask the user to remove it ("−"), add the app again and click Restart.

## 6. Try it

Ask the user to click into any text field, hold the **right ⌥ (Option)** key, speak and release. Words show live in a small window next to the cursor; on release the text is pasted. The log shows timings, e.g. `pasting 64 chars, 0.11s after key up`.

## 7. Optional: LLM cleanup

Without an API key the raw transcript is pasted, which already works well. For filler-word removal and context-aware fixes, the user puts a key into `~/.config/voice-dictate/config.json` (created on first start):

- OpenAI (default): `"llmProvider": "openai"`, `"openaiApiKey": "sk-..."`, model `gpt-6-luna`.
- Anthropic: `"llmProvider": "anthropic"`, `"anthropicApiKey": "sk-ant-..."`, model `claude-haiku-5-5`.

Let the user paste the key into the file themselves; do not ask for it in chat. Then menu → Reload config. All other settings are described in README.md.

## Updating later

```bash
git pull && ./scripts/build-app.sh
```

Then menu → Restart (or quit and `open build/VoiceDictate.app`). With the certificate from step 2 the permissions stay.
