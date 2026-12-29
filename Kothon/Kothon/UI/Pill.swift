import AppKit
import SwiftUI

/// The floating status pill at the bottom of the screen (PRD §4.3). Never takes focus.
@MainActor
final class PillWindowController {
    private let panel: NSPanel
    /// Room for the live-text bubble above the pill.
    private let size = NSSize(width: 560, height: 170)

    init() {
        panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.ignoresMouseEvents = true // click-through, except when the pill offers Copy or Skip
        let host = NSHostingView(rootView: PillView())
        host.frame = NSRect(origin: .zero, size: size)
        panel.contentView = host
        reposition()
        trackInteractivity()
        panel.orderFrontRegardless()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reposition() }
        }
        // Follow the screen with the mouse, like the menu bar does.
        Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.reposition() }
        }
    }

    private func trackInteractivity() {
        withObservationTracking {
            switch DictationController.shared.pill {
            case .notPasted, .polishing: panel.ignoresMouseEvents = false
            default: panel.ignoresMouseEvents = true
            }
        } onChange: {
            Task { @MainActor [weak self] in self?.trackInteractivity() }
        }
    }

    func reposition() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        guard let vf = screen?.visibleFrame else { return }
        let origin = NSPoint(x: vf.midX - size.width / 2, y: vf.minY + 10)
        if panel.frame.origin != origin { panel.setFrameOrigin(origin) }
    }
}

struct PillView: View {
    @State private var c = DictationController.shared
    @State private var settings = AppSettings.shared
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 6) {
            Spacer(minLength: 0)
            if showBubble {
                LiveBubble(text: c.liveText)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
            content
                .animation(.spring(duration: 0.28, bounce: 0.15), value: c.pill)
        }
        .animation(.easeOut(duration: 0.2), value: showBubble)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The live text shows while you speak and while it's being polished.
    private var showBubble: Bool {
        guard !c.liveText.trimmed.isEmpty else { return false }
        switch c.pill {
        case .listening, .polishing: return true
        default: return false
        }
    }

    @ViewBuilder private var content: some View {
        switch c.pill {
        case .idle:
            if settings.showPillWhenIdle {
                Capsule().fill(Color.black.opacity(0.55))
                    .overlay(Capsule().strokeBorder(.white.opacity(0.18)))
                    .frame(width: hovering ? 56 : 40, height: 7)
                    .onHover { hovering = $0 }
                    .help("Kothon — hold \(settings.triggerKey.name) to talk, double-press for hands-free")
            }
        case .startingMic: bar { ProgressView().controlSize(.mini).tint(.white); Text("Starting microphone…") }
        case .listening(let handsFree):
            bar {
                Circle().fill(Theme.danger).frame(width: 7, height: 7)
                Waveform(level: c.level).frame(width: 80, height: 18)
                if let since = c.recordingSince {
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        Text(Self.clock(Date().timeIntervalSince(since))).monospacedDigit()
                    }
                }
                if handsFree { Text("hands-free").foregroundStyle(.white.opacity(0.55)) }
            }
        case .transcribing: bar { ProgressView().controlSize(.mini).tint(.white); Text("Transcribing…") }
        case .refining: bar { ProgressView().controlSize(.mini).tint(.white); Text("Refining your text…") }
        case .polishing:
            // Skip is its own full-height button, so it's easy to hit.
            HStack(spacing: 5) {
                HStack(spacing: 9) {
                    ProgressView().controlSize(.small).tint(.white)
                    Text("Polishing…").foregroundStyle(.white)
                }
                .padding(.leading, 12).padding(.trailing, 15).frame(height: 36)
                .background(Capsule().fill(Theme.pillFill))
                Button { c.skipPolishing() } label: {
                    Text("Skip")
                        .foregroundStyle(Theme.accentInk)
                        .padding(.horizontal, 16).frame(height: 36)
                        .background(Capsule().fill(Theme.accent))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Paste the text as shown, without polishing")
            }
            .font(.system(size: 14, weight: .semibold))
            .environment(\.colorScheme, .dark) // white spinner on the dark pill
            .transition(.scale(scale: 0.6, anchor: .bottom).combined(with: .opacity))
        case .pasting: bar { Text("Pasting…") }
        case .done: bar { Image(systemName: "checkmark").foregroundStyle(Theme.success) }
        case .notPasted(let why):
            bar {
                Image(systemName: "doc.on.clipboard").foregroundStyle(Theme.accent)
                Text(why == "ready" ? "Ready —" : "Not pasted —")
                Text("press \(settings.pasteShortcut.short)").foregroundStyle(Theme.accent)
                Button("Copy") { c.copyLast() }.buttonStyle(.plain).underline()
            }
            .help(why)
        case .message(let text, let isError):
            bar {
                if isError { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.danger) }
                Text(text).lineLimit(1)
            }
        }
    }

    private func bar<C: View>(@ViewBuilder _ inner: () -> C) -> some View {
        HStack(spacing: 8) { inner() }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white)
            .padding(.horizontal, 14).frame(height: 34)
            .background(Capsule().fill(Color.black.opacity(0.86)))
            .overlay(Capsule().strokeBorder(.white.opacity(0.14)))
            .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
            .transition(.scale(scale: 0.6, anchor: .bottom).combined(with: .opacity))
    }

    static func clock(_ t: TimeInterval) -> String {
        String(format: "%d:%02d", Int(t) / 60, Int(t) % 60)
    }
}

/// What you've said so far, above the pill. Shows the last two lines; older text scrolls off the top.
struct LiveBubble: View {
    var text: String

    /// About two lines' worth from the end, cut at a word boundary.
    static func tail(_ text: String, max: Int = 130) -> String {
        guard text.count > max else { return text }
        let cut = text.suffix(max)
        let start = cut.firstIndex(of: " ").map { cut.index(after: $0) } ?? cut.startIndex
        return "…" + cut[start...]
    }

    var body: some View {
        Text(Self.tail(text))
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.white)
            .lineLimit(2)
            .truncationMode(.head)
            .frame(maxWidth: 488, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.pillFill))
            .animation(nil, value: text)
    }
}

/// A simple live waveform driven by the input level.
struct Waveform: View {
    var level: Float
    @State private var history = Array(repeating: Float(0), count: 18)

    var body: some View {
        HStack(spacing: 2.5) {
            ForEach(history.indices, id: \.self) { i in
                Capsule().fill(.white.opacity(0.9))
                    .frame(width: 2.5, height: max(3, CGFloat(history[i]) * 18))
            }
        }
        .onChange(of: level) { _, new in
            history.removeFirst()
            history.append(min(1, new))
        }
        .animation(.linear(duration: 0.08), value: history)
    }
}
