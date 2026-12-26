import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Inserts text at the cursor (PRD §9.2):
///  1. checks the focused element via Accessibility,
///  2. types the text in as keyboard input — the system clipboard is never touched,
///     unless Settings → Clipboard is "Copy to clipboard" (then it's copied and ⌘V-pasted).
@MainActor
final class Inserter {
    enum Focus: Equatable { case editable, notEditable, unknown }

    enum Outcome: Equatable {
        case pasted
        case notPasted(String) // reason
    }

    /// Job ids already inserted — guarantees a result is never pasted twice.
    private var insertedJobs = Set<UUID>()

    static var hasAccessibility: Bool { AXIsProcessTrusted() }

    static func requestAccessibility() {
        let opts = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }

    /// Where a dictation should land: the app, window and text field that had focus when it ended.
    struct Target: @unchecked Sendable {
        let app: NSRunningApplication
        let element: AXUIElement?
        let window: AXUIElement?
    }

    /// Remember the focused field now, so the result can go back there even if the user switches away.
    func captureTarget() -> Target? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        guard Self.hasAccessibility else { return Target(app: app, element: nil, window: nil) }
        Self.enableElectronAccessibility(app.processIdentifier)
        let element = Self.systemFocusedElement()
        var window: AXUIElement?
        if let element, let w: AXUIElement = Self.attr(element, kAXWindowAttribute) { window = w }
        if window == nil {
            let axApp = AXUIElementCreateApplication(app.processIdentifier)
            window = Self.attr(axApp, kAXFocusedWindowAttribute)
        }
        return Target(app: app, element: element, window: window)
    }

    /// Insert `text` for dictation `job` into `target` (the field that was focused when recording ended).
    /// If the user switched apps, tabs or fields meanwhile, the text still goes to that field:
    ///  1. written straight into it via Accessibility (no focus change), or
    ///  2. the original app/window/field is brought back, pasted into, then the user is returned.
    func insert(_ text: String, job: UUID, target: Target?) async -> Outcome {
        guard !insertedJobs.contains(job) else { return .notPasted("already pasted") }
        guard Self.hasAccessibility else { return .notPasted("Accessibility permission is off") }
        if IsSecureEventInputEnabled() { return .notPasted("a password field is active") }

        let front = NSWorkspace.shared.frontmostApplication
        guard let target else { return await pasteHere(text, job: job, front: front) }
        if target.app.isTerminated { return .notPasted("the original app was closed") }

        let sameApp = front?.processIdentifier == target.app.processIdentifier
        // Still in the same place → a normal paste, exactly as before.
        if sameApp, target.element == nil || Self.isFocused(target.element!) || !Self.isAlive(target.element!) {
            return await pasteHere(text, job: job, front: front)
        }
        guard let element = target.element, Self.isAlive(element) else {
            // No field to go back to (app didn't report one): bring its window back and paste.
            guard await bringBack(target, focus: nil) else { return .notPasted("couldn't return to the original app") }
            let outcome = await pasteHere(text, job: job, front: target.app)
            if let front { Self.activate(front) }
            return outcome
        }

        // 1. Write into the remembered field in the background — the user isn't interrupted.
        if Self.insertDirectly(text, into: element) {
            insertedJobs.insert(job)
            return .pasted
        }
        // 2. Go back to it, paste, and return the user to where they are now.
        guard await bringBack(target, focus: element) else {
            if let front, !sameApp { Self.activate(front) }
            return .notPasted("the original text field is no longer open")
        }
        insertedJobs.insert(job)
        await paste(text)
        if let front, !sameApp { Self.activate(front) }
        return .pasted
    }

    private func pasteHere(_ text: String, job: UUID, front: NSRunningApplication?) async -> Outcome {
        if let front { Self.enableElectronAccessibility(front.processIdentifier) }
        if focusedElementState() == .notEditable { return .notPasted("no text field is focused") }
        insertedJobs.insert(job)
        await paste(text)
        return .pasted
    }

    // MARK: Returning to the original field

    /// Bring the target app + window to the front and (if given) focus `focus`. True once it's back.
    private func bringBack(_ target: Target, focus: AXUIElement?) async -> Bool {
        let pid = target.app.processIdentifier
        Self.activate(target.app)
        if let window = target.window {
            let axApp = AXUIElementCreateApplication(pid)
            AXUIElementSetAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, window)
            AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
            AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        }
        for _ in 0..<15 { // up to ~1.5 s
            try? await Task.sleep(for: .milliseconds(100))
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { continue }
            guard let focus else { return true }
            if Self.isFocused(focus) { try? await Task.sleep(for: .milliseconds(80)); return true }
            AXUIElementSetAttributeValue(focus, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        }
        return false
    }

    /// Activation via Accessibility works even when macOS refuses a background app's activate().
    private static func activate(_ app: NSRunningApplication) {
        app.activate()
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetAttributeValue(axApp, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
    }

    /// Replace the field's selection with `text` without focusing it. Only counts as done if the
    /// field's value really changed (some apps accept the call and ignore it).
    private static func insertDirectly(_ text: String, into element: AXUIElement) -> Bool {
        guard let before: String = attr(element, kAXValueAttribute) else { return false }
        var settable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(element, kAXSelectedTextAttribute as CFString, &settable) == .success,
              settable.boolValue else { return false }
        guard AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, text as CFString) == .success
        else { return false }
        let after: String? = attr(element, kAXValueAttribute)
        return after != nil && after != before
    }

    private static func systemFocusedElement() -> AXUIElement? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 1.0)
        return attr(system, kAXFocusedUIElementAttribute)
    }

    /// The element still exists (its app hasn't torn it down).
    private static func isAlive(_ element: AXUIElement) -> Bool {
        var v: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &v)
        return err != .invalidUIElement && err != .cannotComplete
    }

    /// The remembered element is the one with keyboard focus right now.
    private static func isFocused(_ element: AXUIElement) -> Bool {
        if let current = systemFocusedElement(), CFEqual(current, element) { return true }
        let flag: Bool? = attr(element, kAXFocusedAttribute)
        let frontPid = NSWorkspace.shared.frontmostApplication?.processIdentifier
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        return flag == true && pid == frontPid
    }

    private static func attr<T>(_ element: AXUIElement, _ name: String) -> T? {
        AXUIElementSetMessagingTimeout(element, 1.0)
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &v) == .success, let v else { return nil }
        if T.self == AXUIElement.self {
            return CFGetTypeID(v) == AXUIElementGetTypeID() ? (v as! T) : nil
        }
        return v as? T
    }

    /// Paste-last (⌃⌥V): paste regardless of the start app, but still never into a password field.
    func pasteNow(_ text: String) async -> Outcome {
        guard Self.hasAccessibility else { return .notPasted("Accessibility permission is off") }
        if IsSecureEventInputEnabled() { return .notPasted("a password field is active") }
        await paste(text)
        return .pasted
    }

    // MARK: Delivery

    /// Put `text` into the focused field. By default (Settings → Clipboard → "History only") the text is
    /// typed in as keyboard input, so the system clipboard is never touched. With "Copy to clipboard"
    /// it goes on the clipboard (and stays there) and ⌘V pastes it.
    private func paste(_ text: String) async {
        await Self.waitForModifiersReleased() // e.g. ⌃⌥ still held from the paste-last shortcut
        if AppSettings.shared.clipboardMode == .copyToClipboard {
            Self.copyToClipboard(text)
            Self.sendCommandV()
            try? await Task.sleep(for: .milliseconds(150))
        } else {
            await Self.typeText(text)
        }
    }

    /// Type text as Unicode keyboard events (≤16 UTF-16 units each, split on whole characters so
    /// Bangla conjuncts stay intact). Line breaks are sent as ⇧↩ so chat apps don't send the message.
    private static func typeText(_ text: String) async {
        let src = CGEventSource(stateID: .privateState)
        var chunk = ""
        func flush() async {
            guard !chunk.isEmpty else { return }
            let units = Array(chunk.utf16)
            let down = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: true)
            let up = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: false)
            for e in [down, up] {
                e?.flags = []
                e?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            }
            down?.post(tap: .cgSessionEventTap)
            up?.post(tap: .cgSessionEventTap)
            chunk = ""
            try? await Task.sleep(for: .milliseconds(4))
        }
        for ch in text {
            if ch.isNewline {
                await flush()
                let down = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(kVK_Return), keyDown: true)
                let up = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(kVK_Return), keyDown: false)
                down?.flags = .maskShift
                up?.flags = .maskShift
                down?.post(tap: .cgSessionEventTap)
                up?.post(tap: .cgSessionEventTap)
                try? await Task.sleep(for: .milliseconds(4))
                continue
            }
            if chunk.utf16.count + ch.utf16.count > 16 { await flush() }
            chunk.append(ch)
        }
        await flush()
    }

    private static func waitForModifiersReleased() async {
        let mods: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate, .maskShift]
        for _ in 0..<40 { // up to ~1 s
            if CGEventSource.flagsState(.combinedSessionState).intersection(mods).isEmpty { return }
            try? await Task.sleep(for: .milliseconds(25))
        }
    }

    /// Put text on the clipboard for real (only in "Copy to clipboard" mode, or when the user asks).
    static func copyToClipboard(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    private static func sendCommandV() {
        let src = CGEventSource(stateID: .combinedSessionState)
        let vKey = CGKeyCode(kVK_ANSI_V)
        let down = CGEvent(keyboardEventSource: src, virtualKey: vKey, keyDown: true)
        let up = CGEvent(keyboardEventSource: src, virtualKey: vKey, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cgSessionEventTap)
        up?.post(tap: .cgSessionEventTap)
    }

    // MARK: Accessibility focus check

    func focusedElementState() -> Focus {
        let system = AXUIElementCreateSystemWide()
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &value) == .success,
              let v = value, CFGetTypeID(v) == AXUIElementGetTypeID()
        else { return .unknown } // many apps (Electron, games) don't report focus — try anyway
        let element = v as! AXUIElement

        var roleRef: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleRef)
        let role = roleRef as? String ?? ""
        let textRoles: Set<String> = [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole, "AXSearchField"]
        if textRoles.contains(role) { return .editable }

        var settable = DarwinBoolean(false)
        if AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &settable) == .success, settable.boolValue {
            return .editable
        }
        // Web content: contenteditable areas report AXEditable / editable ancestors.
        var editable: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, "AXEditable" as CFString, &editable) == .success,
           (editable as? Bool) == true { return .editable }
        if role == "AXWebArea" || role == kAXGroupRole || role == "AXUnknown" { return .unknown }
        return .notEditable
    }

    /// Chromium/Electron apps only build their accessibility tree when asked.
    private static var electronEnabled = Set<pid_t>()
    private static func enableElectronAccessibility(_ pid: pid_t) {
        guard !electronEnabled.contains(pid) else { return }
        electronEnabled.insert(pid)
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
    }
}
