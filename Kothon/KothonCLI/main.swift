import Foundation

// kothon-cli — developer harness for the Kothon pipeline (PRD §14 eval harness).
//   kothon-cli prepass "<text>"
//   kothon-cli refine "<text>" [more texts…]
//   kothon-cli eval <file.txt>            one utterance per line
//   kothon-cli transcribe <file.wav> gemini|elevenlabs|apple   (keys from GEMINI_API_KEY / ELEVENLABS_API_KEY)

let args = Array(CommandLine.arguments.dropFirst())

final class LockedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var v: T
    init(_ v: T) { self.v = v }
    var value: T { lock.withLock { v } }
    func update(_ f: (inout T) -> Void) { lock.withLock { f(&v) } }
}
guard let cmd = args.first else {
    print("usage: kothon-cli prepass|refine|eval|transcribe …")
    exit(1)
}

func show(_ r: Refiner.Result) {
    print("  pre  : \(r.prePass)")
    print("  final: \(r.final)")
    print(String(format: "  (%@, %.2fs)", r.note, r.seconds))
}

switch cmd {
case "learn":
    // kothon-cli learn "<before>" "<after>"   or   kothon-cli learn   (replays saved corrections.json)
    var pairs: [CorrectionPair] = []
    if args.count >= 3 { pairs = [CorrectionPair(raw: args[1], fixed: args[2])] }
    else if let data = try? Data(contentsOf: AppPaths.corrections) {
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        pairs = (try? d.decode([CorrectionPair].self, from: data)) ?? []
    }
    for p in pairs {
        print("\(p.raw)\n  → \(p.fixed)")
        for c in CorrectionLearner.changes(from: p.raw, to: p.fixed) {
            print("    \(c.learnAtOnce ? "learn" : "wait ") \(c.heard) → \(c.term)")
        }
    }

case "prepass":
    // --dict: use the dictionary saved by the app (including ✨ learned rules).
    var pre = PrePass()
    var texts = Array(args.dropFirst())
    if texts.first == "--dict", let data = try? Data(contentsOf: AppPaths.dictionary) {
        texts.removeFirst()
        pre.dictionary = (try? JSONDecoder().decode([DictionaryEntry].self, from: data)) ?? []
    }
    for t in texts { print(pre.run(t)) }

case "refine", "eval":
    var inputs = Array(args.dropFirst())
    if cmd == "eval", let path = inputs.first {
        inputs = (try String(contentsOfFile: path, encoding: .utf8)).split(separator: "\n").map(String.init).filter { !$0.trimmed.isEmpty }
    }
    let refiner = Refiner(timeout: 120)
    // Warm-up (download + load) so timings below are steady-state.
    let t0 = Date()
    _ = await refiner.refine("this is a warm up sentence to load the model ok")
    print(String(format: "model ready in %.1fs", Date().timeIntervalSince(t0)))
    for t in inputs {
        print("• \(t)")
        show(await refiner.refine(t))
    }

case "check": // kothon-cli check "<flash text>" "<transcribe-1 text>"
    print(await CodeSwitch.check(flash: args[1], reference: args.count > 2 ? args[2] : nil, knownTerms: []))

case "raw":
    let refiner = Refiner()
    for t in args.dropFirst() {
        let pre = PrePass().run(t)
        let out = try await LocalLLM.shared.generate(messages: refiner.buildMessages(for: pre), maxTokens: 300)
        print("• \(pre)\n  → \(out.text)")
    }

case "short": // kothon-cli short <file.wav> "<live text>" — the short-dictation Flash-Lite recheck
    let wav = try Data(contentsOf: URL(fileURLWithPath: args[1]))
    let t0 = Date()
    let flash = try await CodeSwitch.flashTranscribe(wav: wav, apiKey: ProcessInfo.processInfo.environment["GEMINI_API_KEY"] ?? "", vocabulary: [])
    let verdict = await CodeSwitch.check(flash: flash, reference: args[2], knownTerms: [])
    print(String(format: "flash: %@ · %@ · %.2fs", flash, String(describing: verdict), Date().timeIntervalSince(t0)))
    if case .accept(let t) = verdict { print("PASTE: \(PrePass().run(t))") } else { print("PASTE: \(PrePass().run(args[2]))") }

case "live": // kothon-cli live <file.wav> — stream a 16 kHz WAV to Gemini Live in real time
    let wav = try Data(contentsOf: URL(fileURLWithPath: args[1]))
    let samples: [Float] = wav.dropFirst(44).withUnsafeBytes { raw in
        raw.bindMemory(to: Int16.self).map { Float(Int16(littleEndian: $0)) / 32768 }
    }
    let session = GeminiLiveSession(apiKey: ProcessInfo.processInfo.environment["GEMINI_API_KEY"] ?? "",
                                    vocabulary: args.count > 2 ? Array(args.dropFirst(2)) : [])
    let t0 = Date()
    let firstText = LockedBox<Double?>(nil)
    session.onText = { text in
        let t = Date().timeIntervalSince(t0)
        firstText.update { if $0 == nil { $0 = t } }
        print(String(format: "  %5.2fs  %@", t, PrePass().run(text)))
    }
    session.start()
    var i = 0
    while i < samples.count {
        session.send(samples: Array(samples[i ..< min(i + 1600, samples.count)]))
        i += 1600
        try await Task.sleep(for: .milliseconds(100))
    }
    let stop = Date()
    let final = await session.finish()
    print("FINAL: \(final.map { PrePass().run($0) } ?? "nil — \(session.failure ?? "timed out")")")
    print(String(format: "audio %.1fs · first text %.2fs · final %.2fs after stop", Double(samples.count) / 16000,
                 firstText.value ?? -1, Date().timeIntervalSince(stop)))

case "transcribe":
    guard args.count >= 3 else { print("usage: kothon-cli transcribe <file.wav> gemini|elevenlabs|apple"); exit(1) }
    let wav = try Data(contentsOf: URL(fileURLWithPath: args[1]))
    let env = ProcessInfo.processInfo.environment
    let provider: any SpeechProvider = switch args[2] {
    case "gemini": GeminiTranscriber(apiKey: env["GEMINI_API_KEY"] ?? "")
    case "elevenlabs": ElevenLabsTranscriber(apiKey: env["ELEVENLABS_API_KEY"] ?? "")
    default: AppleTranscriber(localeID: args.count > 3 ? args[3] : "bn-IN")
    }
    let t0 = Date()
    let out = try await provider.transcribeWithNote(wav: wav, options: SpeechOptions(vocabulary: ["Figma", "API", "Kothon"]))
    print(out.text)
    print(String(format: "(%.2fs) %@", Date().timeIntervalSince(t0), out.note ?? ""))
    if !args.contains("--no-refine") { show(await Refiner().refine(out.text)) } else { print("  pre  : \(PrePass().run(out.text))") }

default:
    print("unknown command \(cmd)")
}
