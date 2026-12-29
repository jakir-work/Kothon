# Architecture

Kothon is a native macOS app in Swift 6 (SwiftUI and AppKit), generated with XcodeGen from `Kothon/project.yml`.

## From speech to text

1. **Record.** `HotkeyMonitor` detects the key and `AudioRecorder` captures 16 kHz mono audio. It uses `AVCaptureSession` rather than `AVAudioEngine`, which stops when a Bluetooth headset switches to call mode. `MicTest` runs the microphone test in Settings, only after a click.
2. **Transcribe.** If Gemini is the first enabled engine, audio streams to Gemini Live while you speak. If that fails, the recording goes through the engines in the user's order.
3. **Pre-pass.** Rules remove fillers and stutters, turn English words written in Bengali letters back into Latin script, and apply the user's dictionary.
4. **Refine.** Qwen3.5 2B proofreads the text locally through MLX. It is skipped for inputs under 7 words, and for text containing Bangla unless Banglish output is on.
5. **Guard.** If the model changed too much, its output is dropped and the pre-pass text is used.
6. **Insert.** The text goes into the field that was focused when recording stopped, and is saved in History.

### Batch Gemini path

Two calls run in parallel. Gemini Transcribe 1 gives a reliable reference but tends to write English words in Bengali letters. A prompted Flash-Lite call writes each word in its own script but sometimes slips. Flash-Lite's text is used only if it passes checks against the reference (`CodeSwitch.swift`).

## Code map

Paths are relative to `Kothon/Kothon/`, except the last row.

| Path | Role |
|---|---|
| `App/KothonApp.swift` | App delegate, menu bar item, main window |
| `Core/DictationController.swift` | State machine for the steps above |
| `Core/Shared.swift` | Paths, shared models, script statistics |
| `Core/UpdateChecker.swift` | Daily check for a newer GitHub release |
| `Input/` | Recording key, shortcuts, audio capture |
| `Speech/SpeechProviders.swift` | Gemini, ElevenLabs and Apple engines, and the fallback chain |
| `Speech/LiveTranscriber.swift` | Gemini Live streaming |
| `Speech/CodeSwitch.swift` | Flash-Lite prompt and checks |
| `Text/Loanwords.swift`, `Text/PrePass.swift` | English word list and clean-up rules |
| `Text/Refiner.swift`, `Text/Guards.swift` | Local model and the checks on its output |
| `Text/CorrectionLearner.swift` | Learns word rules from History edits |
| `Output/Inserter.swift` | Inserts text into the target field |
| `Data/Stores.swift` | Settings, history, dictionary, Keychain |
| `UI/` | Theme, floating pill, main window pages |
| `Kothon/KothonCLI/main.swift` | `kothon-cli`, a command-line test harness |

## Testing text changes

`kothon-cli` runs parts of the pipeline without the app. `docs/eval/codeswitch/` holds ten mixed Bangla–English clips with expected text and instructions.
