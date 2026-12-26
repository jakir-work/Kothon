# Code-switching eval set

10 synthetic Bangla–English clips (Gemini TTS, 16 kHz mono) — `N.wav` is line N+1 of `expected.txt`.
Some clips also speak the TTS instruction ("Say this naturally…") before the sentence; ignore that part.

Run one clip through the app's real Gemini path (Transcribe 1 + Flash-Lite + checks + pre-pass):

    GEMINI_API_KEY=… Kothon/build/Build/Products/Release/kothon-cli transcribe docs/eval/codeswitch/0.wav gemini --no-refine

Results 2026-12-19: English words in Latin script — Transcribe 1 alone 2%, new pipeline 10/10 clips correct.
Contributions of real recordings are welcome. Only submit a voice you have permission to publish.
