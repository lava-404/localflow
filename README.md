# LocalFlow

Open-source, fully local voice dictation for macOS (Apple Silicon). Hold a shortcut, speak, release: clean, punctuated text appears in whatever app you are using. Speech recognition and text refinement both run on your Mac. No account, no subscription, no audio or text sent anywhere.

Inspired by the behaviour documented in the Wispr Flow research reference (push-to-talk anywhere, edit-free output, conservative editing, graceful fallbacks), but built local-first.

> **Read this first: build status.** This project was written and tested in a Linux sandbox that has no macOS SDK, so the macOS app layer (audio, hotkeys, Accessibility, Core ML, MLX, UI) **has not been compiled or run by its author**. What *was* verified is listed under [Testing status](#testing-status). The first `./scripts/install.sh` on a real Mac is the first real build. If the compiler reports an error, it is most likely a small API mismatch; the code is deliberately plain and modular so it should be quick to fix, and the included GitHub Actions workflow lets you check builds on a macOS runner. Please treat the first build as the real test.

## Install

Requirements: Apple Silicon Mac, macOS 14 (Sonoma) or newer, **full Xcode** (Xcode is needed to compile the GPU shaders of the MLX runtime; Command Line Tools alone are not enough). On Xcode 26 or newer also install the Metal toolchain once: `xcodebuild -downloadComponent MetalToolchain`.

```bash
unzip LocalFlow-source.zip && cd LocalFlow
./scripts/install.sh
```

That runs the self-tests, builds a release app, signs it ad-hoc, copies it to `/Applications` and launches it. The first build downloads and compiles dependencies and takes several minutes. To only build: `./scripts/build_app.sh` produces `dist/LocalFlow.app`, `dist/LocalFlow-macos-arm64.zip` and `dist/LocalFlow.dmg`.

A normal user can then share the resulting `.zip`/`.dmg`; on another Mac, right-click the app > Open the first time (it is not notarised).

### First run (Setup page opens automatically)
1. **Microphone**: allow.
2. **Accessibility**: needed to paste into other apps and read the text around the cursor. Add LocalFlow in System Settings > Privacy & Security > Accessibility.
3. **Input Monitoring**: needed for the global shortcut.
4. **Speech model**: pick one and press Download (one-time, from Hugging Face). The first load also compiles the Core ML model for your Neural Engine.
5. Optional: Models > download a language model for grammar and clarity edits.

Then click any text field, hold **Control+Option**, speak, release.

### Keeping permissions between builds
Ad-hoc signed builds change identity on each rebuild, so macOS may ask for permissions again. Create a self-signed code-signing certificate in Keychain Access (Certificate Assistant > Create a Certificate > Code Signing) and build with `CODESIGN_IDENTITY="My Cert Name" ./scripts/install.sh`.

## Using it

| Action | Default |
|---|---|
| Push to talk (hold, release to insert) | Control+Option (configurable; Fn works, see below) |
| Hands-free (toggle) | Control+Option+Space, or double-tap push-to-talk |
| Cancel | Esc (or press hands-free again within 0.5 s) |
| Paste last transcript | Control+Command+V |

Spoken control always wins over inference: say "comma", "period", "question mark", "exclamation point", "colon", "semicolon", "em dash", "new line", "new paragraph", "open/close paren", "open/close quote". Say "first ... second ... third ..." (or "1 ... 2 ... 3 ...") to get a numbered list. Corrections such as "at 2, actually 3" and "scratch that" are resolved. Ending with "press enter" (opt-in) presses Return after pasting.

The app lives in the menu bar (waveform icon). The window has History (copy, copy original, retry from the stored recording), Setup, Writing (cleanup level, tone per app type), Dictionary, Snippets, Models, Settings.

**Using Fn:** set System Settings > Keyboard > "Press 🌐 key to" to "Do Nothing", then record Fn as the shortcut in Settings.

## What it does

Pipeline for each dictation:

1. Hotkey pressed: audio engine starts, the focused app and the text around the cursor are read in the background (Accessibility), and the models start loading so load time overlaps with you speaking.
2. Audio (16 kHz mono) is energy-checked: silence is rejected, leading and trailing silence is trimmed.
3. **Whisper** (WhisperKit, Core ML, Neural Engine) transcribes. Dictionary words are passed as a recognition prompt.
4. **Rules** (fast, deterministic, unit-tested): snippets and dictionary corrections, "scratch that" and number/day/month self-corrections, filler and stutter removal, spoken punctuation, then later lists, capitalisation matching the text before the cursor, spacing, and the final-period rules per tone.
5. **Local LLM** (MLX, Qwen2.5 4-bit, optional, only for longer dictations): grammar and clarity edit. Its output is rejected, and the rule-based result used, if it adds chatter, changes numbers, drops protected names, invents words, or changes length implausibly.
6. Text is inserted by pasting (Cmd+V, on the key that types "v" in your layout) and the previous clipboard is restored. Dictated text is flagged so clipboard managers skip it.

AI apps and terminals get plain text (no list or tone formatting). Password fields, password managers and secure input are never read.

## Models

| Role | Models (selectable in Models) | Approx. size |
|---|---|---|
| Speech | Whisper Base (English), **Whisper Small (English, default)**, Whisper Large-v3 Turbo (multilingual) | 145 MB / 490 MB / 632 MB |
| Language | Qwen2.5 0.5B, **1.5B (default)**, 3B Instruct 4-bit (MLX) | 290 MB / 870 MB / 1.75 GB |

Speech models come from `argmaxinc/whisperkit-coreml`, language models from `mlx-community` on Hugging Face. Files live under `~/Library/Application Support/LocalFlow/Models`. After downloading, no network access is used. Delete the folder or use Remove in the app to reclaim space. Approximate sizes are estimates, not measured.

## Performance design

- Nothing runs while idle: no audio engine, no polling, no timers except a one-shot idle-unload timer per loaded model. A 2 s retry timer exists only until the global shortcut could be installed.
- Models load on the first key press and unload after a configurable idle time (default 10 min speech, 5 min language model). The MLX buffer cache is capped at 32 MB.
- Neural Engine for the Whisper encoder and decoder; MLX on the GPU for the LLM; CPU stays mostly free.
- The LLM is skipped for short text, has a 4 s deadline, runs at temperature 0, and caches identical requests.
- Audio is trimmed before inference; long recordings use VAD chunking.
- Single process, no helper services, no Electron.

Latency targets are design goals, **not measurements**: I could not run the models. Expect the rules-only path (LLM off) to be fastest; the first dictation after a long idle also pays model-load time.

## Testing status

Verified in the sandbox (real Swift 6.0.3 compiler on Linux):
- `LocalFlowCore` (the entire text engine, prompts, output validator, silence/speech detection, app categoriser) compiles, and `localflow-selftest` passes **96/96** checks covering fillers, stutters, backtrack, spoken punctuation, lists, capitalisation with context, final-period/tone rules, dictionary and snippets, press-enter, validator rejection cases, and the rules + simulated-LLM path. Run it anywhere with `./scripts/selftest.sh`.
- The dependency set resolves (WhisperKit 0.12.0, mlx-swift-examples 2.21.2, mlx-swift 0.21.2, swift-transformers 0.1.24), and the WhisperKit and MLX calls in the app were written against the actual sources of those exact versions.

**Not verified (needs a Mac):** compilation of the `LocalFlow` app target, microphone capture, event tap, Accessibility reads, pasting into real apps, model downloads, model quality and speed, the UI, and the packaging script (including MLX finding `mlx.metallib` beside the executable). Model folder names (`openai_whisper-small.en` etc.) are from memory of the WhisperKit repo; if a download fails with "not found", adjust `Sources/LocalFlow/ModelCatalog.swift`.

## Limitations (honest list)

- Apple Silicon and macOS 14+ only. Not notarised, not sandboxed (impossible for a global dictation tool).
- Text is inserted by clipboard paste, like Wispr Flow. Apps that block pasting, some remote desktops, and some terminals in odd modes may not accept it; use Paste last transcript. If the paste is missed there is no automatic detection or notification (macOS gives no reliable signal).
- Context reading depends on the app exposing Accessibility text. Native apps work well; Chrome and Electron apps expose text only when their accessibility mode is on, otherwise LocalFlow falls back to no context.
- macOS Secure Keyboard Entry (for example some terminals) blocks global shortcuts. Mouse-button shortcuts, Caps Lock shortcuts and left/right-specific modifiers are not supported.
- Lists are inserted as plain text ("1. item"), not rich lists.
- No code-aware file tagging, no Command Mode / rewrite-selection, no Notetaker. Auto-mute of music is not implemented.
- Mixed-language sentences depend on Whisper; use the multilingual model. Rule-based cleanup (fillers, corrections, lists) is English-only; other languages get Whisper's own punctuation plus the LLM.
- Dictionary entries bias recognition through Whisper's prompt (up to 40 words) and fix known mis-hearings; there is no learning from your edits.
- Self-correction rules are intentionally conservative ("I actually enjoyed it" is untouched); anything subtler relies on the optional LLM.
- If the settings file format changes between versions, settings reset to defaults.

## Project layout

```
Package.swift                SwiftPM manifest
Sources/LocalFlowCore/       Pure Foundation: rules engine, prompts, validator, audio analysis (tested)
Sources/LocalFlow/           macOS app: hotkeys, audio, WhisperKit, MLX, context, insertion, SwiftUI UI
Sources/localflow-selftest/  Test runner (no XCTest needed)
Resources/                   Info.plist, app icon
scripts/                     build_app.sh, install.sh, selftest.sh
.github/workflows/build.yml  macOS CI build
```

Data: `~/Library/Application Support/LocalFlow/` (settings, personalisation, history, models, recordings). To uninstall: delete `/Applications/LocalFlow.app` and that folder.

## Development

Open `Package.swift` in Xcode (File > Open) to edit, run and debug. Edit rules in `Sources/LocalFlowCore` and add cases to `Sources/localflow-selftest/main.swift`; `./scripts/selftest.sh` runs in seconds.

## Troubleshooting

- *Shortcut does nothing*: Settings > Permissions must show Accessibility and Input Monitoring granted; after granting, shortcuts activate within a couple of seconds. Remove and re-add LocalFlow in the permission list if it was rebuilt with a different signature.
- *"Metal toolchain missing" / shader errors at build*: use full Xcode and run `xcodebuild -downloadComponent MetalToolchain`.
- *Language model never runs*: it is skipped for dictations shorter than 6 words (4 in Medium), when cleanup is None, and in AI apps/terminals.
- *Logs*: `log stream --predicate 'subsystem == "dev.localflow.app"'` shows per-dictation timing.

## Licences

LocalFlow: MIT. Dependencies: WhisperKit (MIT), MLX / mlx-swift / mlx-swift-examples (MIT), swift-transformers (Apache-2.0). Whisper models: MIT (OpenAI). Qwen2.5 0.5B and 3B: check each model card (the 3B uses the Qwen research licence); 1.5B is Apache-2.0.
