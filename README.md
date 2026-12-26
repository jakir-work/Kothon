<p align="center">
  <img src="docs/brand/kothon-icon-1024.png" width="160" alt="Kothon app icon">
</p>

<h1 align="center">Kothon · কথন</h1>

<p align="center">Voice-to-text for macOS that handles mixed Bangla and English.</p>

Hold a key, speak, and Kothon types the text where your cursor is. English words stay in Latin script, Bangla stays in Bengali script, and nothing is translated:

> আজকে client এর সাথে meeting আছে, তারপর আমি landing page এর design টা finalize করবো।

Kothon is at an early stage (v0.1). There is no prebuilt download yet, so you build it from source.

## Features

- **Two ways to record:** hold Right Option to talk, or double-press it for hands-free. The key can be changed.
- **Live transcript** while you speak, using Gemini Live.
- **Choice of speech engines:** Gemini, ElevenLabs Scribe v3 and Apple on-device, tried in the order you set. You bring your own API keys.
- **Local clean-up:** rules remove fillers and stutters. A small model (Qwen3.5 2B) proofreads longer English-only dictations on your Mac.
- **Learns from you:** correct a result in History and Kothon remembers the word.
- **Leaves your clipboard alone** by default. Results are kept in Kothon's History.

## Requirements

- A Mac with Apple Silicon. Intel Macs and Windows are not supported.
- macOS 26 or later
- Xcode with the Metal Toolchain, and [XcodeGen](https://github.com/yonaskolb/XcodeGen)
- A [Gemini API key](https://aistudio.google.com/apikey) for the best Bangla–English results
- About 1.6 GB of disk space for the clean-up model, downloaded from Hugging Face

## Build and install

Install the tools:

```bash
brew install xcodegen
xcodebuild -downloadComponent MetalToolchain
```

Build from the `Kothon/` folder inside the repository:

```bash
cd Kothon
xcodegen generate
xcodebuild -project Kothon.xcodeproj -scheme Kothon -configuration Release \
  -derivedDataPath build -skipMacroValidation -skipPackagePluginValidation build
```

Copy the app to Applications and open it:

```bash
ditto build/Build/Products/Release/Kothon.app /Applications/Kothon.app
open /Applications/Kothon.app
```

Then grant the Microphone and Accessibility permissions, and add your API key on the Engines page.

The build is ad-hoc signed by default, so macOS may ask for the Accessibility permission again after a rebuild. To avoid that, sign with your own certificate: see [`Signing.local.xcconfig.example`](Kothon/Config/Signing.local.xcconfig.example).

## Shortcuts

| Action | Default |
|---|---|
| Push-to-talk | Hold Right Option |
| Hands-free start / stop | Double-press Right Option |
| Cancel | Esc |
| Paste the last result | ⌃⌥V |

## Privacy

- **Gemini:** your audio is sent to Google. On the free tier, Google may use it to improve its products, and humans may review it.
- **ElevenLabs:** your audio is sent to ElevenLabs.
- **Apple on-device:** nothing leaves your Mac. It is a backup, because it writes Bangla in Latin letters and misses more English words.
- API keys are stored in the macOS Keychain. History, dictionary and the last recording are stored in `~/Library/Application Support/Kothon/`.
- Once a day, Kothon asks GitHub whether a newer release exists. You can turn this off in Settings.
- Kothon has no account system and no telemetry.

## Contributing

Bug reports and pull requests are welcome. Start with [CONTRIBUTING.md](CONTRIBUTING.md), and see [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for how the app works. Report security problems as described in [SECURITY.md](SECURITY.md).

## License

The code is released under the [MIT License](LICENSE). The Kothon name and logo are not covered by it: please use your own name and icon if you distribute a modified version.

Kothon uses [MLX Swift LM](https://github.com/ml-explore/mlx-swift-lm), [swift-transformers](https://github.com/huggingface/swift-transformers) and [swift-huggingface](https://github.com/huggingface/swift-huggingface). These packages and the downloaded model have their own licenses.
