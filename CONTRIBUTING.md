# Contributing to Kothon

Thanks for helping. Issues and pull requests can be in English or Bangla.

## Before you start

- For anything larger than a small fix, open an issue first so we can agree on the approach.
- Kothon aims to stay simple and light, so new features need a clear everyday use.
- Kothon supports only macOS on Apple Silicon for now.

## Development

1. Build the app by following the [README](README.md#build-and-install).
2. Change settings in `Kothon/project.yml`, not in the Xcode project, which is generated. Run `xcodegen generate` after adding or moving files.
3. Read [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) to find the right file.

There is no automated test suite yet. For changes to transcription or text rules, build the `KothonCLI` scheme and run the [evaluation clips](docs/eval/codeswitch/README.md).

## Rules for text changes

- English words stay in Latin script and Bangla stays in Bengali script. Never translate.
- Do not add a word to `Loanwords.swift` if its Bengali spelling is also a Bangla word (for example বল or কল).
- Do not copy dictated text to the system clipboard by default.

## Pull requests

- Keep each pull request to one change, and say how you tested it.
- Never commit API keys, signing details or private recordings.
- By contributing, you agree that your work is released under the [MIT License](LICENSE).
