import AppKit
import CoreGraphics

/// Global keyboard handling (PRD §5.1, user decision 2026-12-19):
///  • Hold Right Option  → push-to-talk. Recording stops when the key is released.
///  • Double-press Right Option → hands-free recording until Right Option is double-pressed again.
///  • Esc while recording → cancel.
///  • Paste-last shortcut (default ⌃⌥V) → paste the last result.
/// Uses a CGEventTap (needs Accessibility permission).
/// Runs on the main run loop only (the tap source is added to the main run loop).
final class HotkeyMonitor: @unchecked Sendable {
    enum Event {
        case holdStart          // Right Option went down: start recording (may still turn out to be a tap)
        case holdEnd            // released after a real hold: stop and process
        case discard            // a short tap or Right Option used with another key: stop, throw away
        case toggleStart        // double-press: hands-free recording begins
        case toggleEnd          // double-press again: stop and process
        case cancel             // Esc
        case pasteLast
    }

    var onEvent: ((Event) -> Void)?
    /// Whether Kothon is currently recording/processing (Esc only matters then).
    var isBusy: () -> Bool = { false }
    var pasteLastShortcut: PasteShortcut = .controlOptionV

    /// The key that starts recording (hold or double-press). Changeable in Settings.
    var trigger: TriggerKey = .rightOption {
        didSet { if trigger != oldValue { rightOptionDown = false; mode = .idle } }
    }
    private let tapMaxDuration: TimeInterval = 0.30
    private let doublePressWindow: TimeInterval = 0.45

    private enum Mode { case idle, holding, toggle }
    private var mode = Mode.idle
    private var rightOptionDown = false
    private var pressTime = Date.distantPast
    private var lastTapTime = Date.distantPast       // last short tap while idle
    private var lastToggleTapTime = Date.distantPast // last tap while in hands-free mode
    private var chorded = false

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var retryTimer: Timer?

    var isRunning: Bool { tap != nil }

    func start() {
        guard tap == nil else { return }
        let mask = (1 << CGEventType.flagsChanged.rawValue) | (1 << CGEventType.keyDown.rawValue)
        let me = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: { _, type, event, refcon in
                let monitor = Unmanaged<HotkeyMonitor>.fromOpaque(refcon!).takeUnretainedValue()
                return monitor.handle(type: type, event: event)
            }, userInfo: me)
        else {
            // No Accessibility permission yet — try again shortly.
            if retryTimer == nil {
                retryTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.start() }
            }
            return
        }
        retryTimer?.invalidate()
        retryTimer = nil
        self.tap = tap
        runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        case .flagsChanged:
            if event.getIntegerValueField(.keyboardEventKeycode) == trigger.keyCode {
                let down = trigger.isDown(event.flags)
                if down != rightOptionDown {
                    rightOptionDown = down
                    down ? rightOptionPressed() : rightOptionReleased()
                }
            } else if rightOptionDown {
                chorded = true // another modifier while Right Option is held
            }
        case .keyDown:
            let code = event.getIntegerValueField(.keyboardEventKeycode)
            if pasteLastShortcut.matches(keyCode: code, flags: event.flags) {
                DispatchQueue.main.async { self.onEvent?(.pasteLast) }
                return nil // swallow the shortcut
            }
            if rightOptionDown { chorded = true } // e.g. Right Option + e for special characters
            if code == 53, mode != .idle || isBusy() { // Esc
                mode = .idle
                DispatchQueue.main.async { self.onEvent?(.cancel) }
            }
        default:
            break
        }
        return Unmanaged.passUnretained(event)
    }

    private func emit(_ e: Event) { DispatchQueue.main.async { self.onEvent?(e) } }

    private func rightOptionPressed() {
        let now = Date()
        pressTime = now
        chorded = false
        switch mode {
        case .idle:
            if now.timeIntervalSince(lastTapTime) < doublePressWindow {
                lastTapTime = .distantPast
                lastToggleTapTime = .distantPast
                mode = .toggle
                emit(.toggleStart)
            } else {
                mode = .holding
                emit(.holdStart)
            }
        case .toggle:
            if now.timeIntervalSince(lastToggleTapTime) < doublePressWindow {
                mode = .idle
                lastToggleTapTime = .distantPast
                lastTapTime = .distantPast
                emit(.toggleEnd)
            } else {
                lastToggleTapTime = now
            }
        case .holding:
            break
        }
    }

    private func rightOptionReleased() {
        guard mode == .holding else { return }
        mode = .idle
        let held = Date().timeIntervalSince(pressTime)
        if chorded {
            emit(.discard)
        } else if held < tapMaxDuration {
            lastTapTime = Date() // could be the first half of a double-press
            emit(.discard)
        } else {
            emit(.holdEnd)
        }
    }

    /// Called when the controller stops on its own (e.g. max length, error).
    func reset() {
        mode = .idle
    }
}

/// Single keys that work well for hold-to-talk and double-press (modifier keys don't type anything).
enum TriggerKey: String, CaseIterable, Identifiable, Codable {
    case rightOption, leftOption, rightCommand, rightControl, rightShift, fn
    var id: String { rawValue }

    var keyCode: Int64 {
        switch self {
        case .rightOption: 61
        case .leftOption: 58
        case .rightCommand: 54
        case .rightControl: 62
        case .rightShift: 60
        case .fn: 63
        }
    }

    /// Device-specific modifier bits (NX_DEVICE…KEYMASK) tell left and right keys apart.
    func isDown(_ flags: CGEventFlags) -> Bool {
        let raw = flags.rawValue
        switch self {
        case .rightOption: return raw & 0x40 != 0
        case .leftOption: return raw & 0x20 != 0
        case .rightCommand: return raw & 0x10 != 0
        case .rightControl: return raw & 0x2000 != 0
        case .rightShift: return raw & 0x04 != 0
        case .fn: return flags.contains(.maskSecondaryFn)
        }
    }

    var name: String {
        switch self {
        case .rightOption: "Right Option"
        case .leftOption: "Left Option"
        case .rightCommand: "Right Command"
        case .rightControl: "Right Control"
        case .rightShift: "Right Shift"
        case .fn: "Fn / Globe"
        }
    }

    var symbol: String {
        switch self {
        case .rightOption: "Right ⌥"
        case .leftOption: "Left ⌥"
        case .rightCommand: "Right ⌘"
        case .rightControl: "Right ⌃"
        case .rightShift: "Right ⇧"
        case .fn: "fn 🌐"
        }
    }

    var note: String? {
        switch self {
        case .fn: "Set System Settings › Keyboard › “Press 🌐 key to” to “Do Nothing”, or macOS will also react to it."
        case .rightControl: "Most MacBook keyboards have no Right Control — use this with an external keyboard."
        default: nil
        }
    }
}

enum PasteShortcut: String, CaseIterable, Identifiable, Codable {
    case controlOptionV, controlB, controlCommandV, none
    var id: String { rawValue }
    var label: String {
        switch self {
        case .controlOptionV: "⌃⌥V  (recommended)"
        case .controlB: "⌃B  (overrides ⌃B in text fields & Terminal)"
        case .controlCommandV: "⌃⌘V"
        case .none: "Off"
        }
    }
    var short: String {
        switch self {
        case .controlOptionV: "⌃⌥V"
        case .controlB: "⌃B"
        case .controlCommandV: "⌃⌘V"
        case .none: "—"
        }
    }

    func matches(keyCode: Int64, flags: CGEventFlags) -> Bool {
        let relevant: CGEventFlags = [.maskControl, .maskAlternate, .maskCommand, .maskShift]
        let f = flags.intersection(relevant)
        switch self {
        case .controlOptionV: return keyCode == 9 && f == [.maskControl, .maskAlternate]
        case .controlB: return keyCode == 11 && f == [.maskControl]
        case .controlCommandV: return keyCode == 9 && f == [.maskControl, .maskCommand]
        case .none: return false
        }
    }
}
