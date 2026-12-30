import AppKit
import MicLinkCore

enum Engine: String, CaseIterable {
    case local = "Local Whisper"
    case german = "Whisper · DE"
    case tiny = "TinyASR · DE"
    case fluid = "FluidVoice"
}

enum SendKey: String, CaseIterable {
    case enter = "Return"
    case cmdEnter = "⌘ Return"
    case ctrlEnter = "⌃ Return"
    case disabled = "Off"

    var flags: CGEventFlags {
        switch self {
        case .cmdEnter: return .maskCommand
        case .ctrlEnter: return .maskControl
        default: return []
        }
    }
}

enum Phase: Equatable {
    case idle, listening, processing, review
}

enum Intent: Equatable {
    case start, stop, send, ignore
}

// Link-only firmware uses the same button for a short, visibly marked review window.
// A rejected press never gets queued for future delivery.
struct Controls {
    private(set) var phase: Phase = .idle
    var linkOnly = false
    private var readyAt: Double = 0
    private(set) var deadline: Double = 0
    private var last: [MicButton:Double] = [:]

    mutating func press(_ key: MicButton, now: Double, canSend: Bool) -> Intent {
        guard key != .power, now.isFinite, now - (last[key] ?? -.infinity) >= 0.38, !linkOnly || key == .link else { return .ignore }
        last[key] = now
        if phase == .review && now >= deadline { phase = .idle; return .ignore }
        switch phase {
        case .idle, .review:
            if key == .record || (linkOnly && phase == .idle) {
                phase = .listening
                return .start
            }
            guard phase == .review, key == .link, canSend, now >= readyAt else { return .ignore }
            phase = .idle
            return .send
        case .listening:
            guard linkOnly || key == .record else { return .ignore }
            phase = .processing
            return .stop
        case .processing: return .ignore
        }
    }
    mutating func inserted(now: Double, canSend: Bool) {
        guard phase == .processing else { return }
        phase = canSend ? .review : .idle
        readyAt = now + (linkOnly ? 0.65 : 0)
        deadline = now + (linkOnly ? 8 : 90)
    }
    mutating func reset() { phase = .idle; deadline = 0 }
}

struct Editor {
    let pid: pid_t
    let field: AXUIElement
    let window: AXUIElement
    let name: String
    let count: Int?
    let cursor: Int?
    let terminal: Bool

    static func terminalApp(_ bundle: String) -> Bool {
        ["com.mitchellh.ghostty", "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable",
         "org.alacritty", "com.github.wez.wezterm", "com.cmuxterm.app"].contains(bundle)
    }
    static func terminalSurface(bundle: String, role: String, subrole: String, hint: String, editable: Bool) -> Bool {
        guard !subrole.localizedCaseInsensitiveContains("secure"), !role.localizedCaseInsensitiveContains("secure"),
              !["AXButton", "AXMenuItem", "AXCheckBox", "AXSheet", "AXDialog", "AXToolbar", "AXLink"].contains(role)
              else { return false }
        if terminalApp(bundle) { return true }
        guard ["com.openai.codex", "com.openai.chat", "com.anthropic.claudefordesktop", "com.t3tools.t3code",
               "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "dev.zed.Zed"].contains(bundle) else { return false }
        if hint.localizedCaseInsensitiveContains("terminal") || hint.localizedCaseInsensitiveContains("xterm") { return true }
        return false
    }

    static func attr(_ item: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(item, name as CFString, &value) == .success else { return nil }
        return value
    }
    static func element(_ item: AXUIElement, _ name: String) -> AXUIElement? {
        guard let value = attr(item, name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }
    static func cursorPosition(_ field: AXUIElement) -> Int? {
        guard let v = attr(field, kAXSelectedTextRangeAttribute), CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(v as! AXValue, .cfRange, &range), range.location >= 0 else { return nil }
        return range.location
    }
    static func eligible(role: String, subrole: String, editable: Bool, bundle: String) -> Bool {
        guard !subrole.localizedCaseInsensitiveContains("secure"), !role.localizedCaseInsensitiveContains("secure") else { return false }
        return editable || ["AXTextArea", "AXTextField", "AXSearchField", "AXComboBox"].contains(role)
    }
    // Hit testing uses macOS screen coordinates. Prefer the editable field under
    // the pointer in the active app. Never click links or move focus to another app.
    static func atCursor() -> Editor? {
        let focused = capture()
        if focused?.terminal == true { return focused }
        guard AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != getpid(), var point = CGEvent(source: nil)?.location else { return focused }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, 0.18)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(ax, Float(point.x), Float(point.y), &hit) == .success else { return focused }
        var candidate = hit
        for _ in 0..<7 {
            guard let item = candidate else { break }
            let role = attr(item, kAXRoleAttribute) as? String ?? ""
            let subrole = attr(item, kAXSubroleAttribute) as? String ?? ""
            if subrole.localizedCaseInsensitiveContains("secure") { return nil }
            if ["AXWindow","AXWebArea","AXButton","AXLink","AXToolbar","AXApplication"].contains(role) { break }
            if eligible(role: role, subrole: subrole, editable: attr(item, "AXEditable") as? Bool == true,
                        bundle: app.bundleIdentifier ?? ""), attr(item, kAXEnabledAttribute) as? Bool != false {
                guard let front = element(ax, kAXFocusedWindowAttribute),
                      let parent = element(item, kAXWindowAttribute), CFEqual(front, parent) else { return focused }
                if focused == nil || !CFEqual(focused!.field, item) {
                    guard AXUIElementSetAttributeValue(item, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success,
                          let actual = capture(), CFEqual(actual.field, item) else { return nil }
                }
                // Place an insertion point, never a one-character replacement.
                // Some browser editors only expose the current caret.
                var rangeValue: CFTypeRef?
                if let p = AXValueCreate(.cgPoint, &point),
                   AXUIElementCopyParameterizedAttributeValue(item, kAXRangeForPositionParameterizedAttribute as CFString,
                                                               p, &rangeValue) == .success,
                   let value = rangeValue, CFGetTypeID(value) == AXValueGetTypeID() {
                    var r = CFRange()
                    if AXValueGetValue(value as! AXValue, .cfRange, &r), r.location >= 0 {
                        r.length = 0
                        if let caret = AXValueCreate(.cfRange, &r) {
                            _ = AXUIElementSetAttributeValue(item, kAXSelectedTextRangeAttribute as CFString, caret)
                        }
                    }
                }
                guard let target = capture(), CFEqual(target.field, item) else { return nil }
                return target
            }
            candidate = element(item, kAXParentAttribute)
        }
        return focused
    }

    static func capture() -> Editor? {
        guard AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != getpid() else { return nil }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, 0.18)
        let bundle = app.bundleIdentifier ?? ""
        if ["com.anthropic.claudefordesktop", "com.openai.chat", "com.openai.codex", "com.google.Chrome",
            "com.tinyspeck.slackmacgap"].contains(bundle), attr(ax, "AXManualAccessibility") as? Bool != true {
            AXUIElementSetAttributeValue(ax, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        }
        guard let window = element(ax, kAXFocusedWindowAttribute) ?? element(ax, kAXMainWindowAttribute) else { return nil }
        let responder = element(ax, kAXFocusedUIElementAttribute)
        guard let field = responder ?? (terminalApp(bundle) || bundle == "com.openai.codex" ? window : nil) else { return nil }
        let role = attr(field, kAXRoleAttribute) as? String ?? "AXUnknown"
        var settable = DarwinBoolean(false)
        AXUIElementIsAttributeSettable(field, kAXSelectedTextAttribute as CFString, &settable)
        let subrole = attr(field, kAXSubroleAttribute) as? String ?? ""
        let editable = attr(field, "AXEditable") as? Bool == true || settable.boolValue
        // An arbitrary web container is not a terminal. Look for an actual terminal
        // responder or a parent such as the terminal wrapper in a code editor.
        var hint = ""
        var node: AXUIElement? = field
        for _ in 0..<5 {
            guard let item = node else { break }
            let role = attr(item, kAXRoleAttribute) as? String
            if role == "AXWindow" || role == "AXApplication" { break }
            hint += " " + (attr(item, kAXIdentifierAttribute) as? String ?? "")
            hint += " " + (attr(item, kAXRoleDescriptionAttribute) as? String ?? "")
            hint += " " + ((attr(item, "AXDOMClassList") as? [String]) ?? []).joined(separator: " ")
            if !editable { hint += " " + (attr(item, kAXDescriptionAttribute) as? String ?? "") }
            if hint.localizedCaseInsensitiveContains("terminal") || hint.localizedCaseInsensitiveContains("xterm") { break }
            node = element(item, kAXParentAttribute)
        }
        let terminal = terminalSurface(bundle: bundle, role: role, subrole: subrole, hint: hint, editable: editable)
        guard terminal || eligible(role: role, subrole: subrole, editable: editable, bundle: bundle),
              attr(field, kAXEnabledAttribute) as? Bool != false,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else { return nil }
        return Editor(pid: app.processIdentifier, field: field, window: window, name: app.localizedName ?? "editor",
                      count: attr(field, kAXNumberOfCharactersAttribute) as? Int, cursor: cursorPosition(field), terminal: terminal)
    }
    func current() -> Editor? {
        guard let other = Editor.capture(), other.pid == pid, other.terminal == terminal, CFEqual(other.window, window),
              CFEqual(other.field, field) else { return nil }
        return other
    }
    func changed(from prior: Editor) -> Bool {
        if let n = count, let old = prior.count, n > 0, n != old { return true }
        if let n = cursor, let old = prior.cursor, n > old { return true }
        return false
    }
}

enum Keyboard {
    static var clear: Bool {
        CGEventSource.flagsState(.combinedSessionState).intersection([.maskShift,.maskControl,.maskAlternate,.maskCommand]).isEmpty
    }
    static func shortcut(_ code: CGKeyCode, flags: CGEventFlags, to editor: Editor) -> Bool {
        guard let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false),
              editor.current() != nil, clear else { return false }
        down.flags = flags; up.flags = flags
        down.postToPid(editor.pid); up.postToPid(editor.pid)
        return true
    }
    static func send(_ key: SendKey, to editor: Editor) -> Bool {
        guard key != .disabled, let now = editor.current() else { return false }
        if !editor.terminal && (now.count == 0 || (now.count != nil && now.count != editor.count)) { return false }
        return shortcut(36, flags: key.flags, to: editor)
    }
    static func copyFallback(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        let pb = NSPasteboard.general
        pb.prepareForNewContents(with: .currentHostOnly)
        return pb.setString(text, forType: .string)
    }
    static func singleLine(_ text: String) -> String {
        text.components(separatedBy: CharacterSet.controlCharacters.union(.newlines))
            .filter { !$0.isEmpty }.joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }

    // Some terminal surfaces only provide the Edit menu as a reliable entry
    // point. Use the plain, unmodified Paste menu item (⌘V), never Paste & Run.
    static func menuPaste(_ editor: Editor) -> Bool {
        let ax = AXUIElementCreateApplication(editor.pid)
        AXUIElementSetMessagingTimeout(ax, 0.15)
        guard let bar = Editor.element(ax, kAXMenuBarAttribute),
              let menus = Editor.attr(bar, kAXChildrenAttribute) as? [AXUIElement] else { return false }
        for item in menus {
            let name = Editor.attr(item, kAXTitleAttribute) as? String ?? ""
            guard ["Edit","Bearbeiten"].contains(name),
                  let menu = (Editor.attr(item, kAXChildrenAttribute) as? [AXUIElement])?.first,
                  let actions = Editor.attr(menu, kAXChildrenAttribute) as? [AXUIElement] else { continue }
            for action in actions {
                guard let title = Editor.attr(action, kAXTitleAttribute) as? String,
                      ["Paste","Einfügen","Einsetzen"].contains(title),
                      Editor.attr(action, kAXEnabledAttribute) as? Bool == true,
                      editor.current() != nil, clear else { continue }
                return AXUIElementPerformAction(action, kAXPressAction as CFString) == .success
            }
        }
        return false
    }
    // A standard Paste participates in the editor’s own Undo history.
    // Never replace a newer clipboard item on restore.
    static func insert(_ transcript: String, into editor: Editor) -> Bool {
        let text = editor.terminal ? singleLine(transcript) : transcript
        guard !text.isEmpty, editor.current() != nil, clear else { return false }
        let pb = NSPasteboard.general
        let previousCount = pb.changeCount
        var originals: [NSPasteboardItem] = []
        for obj in pb.pasteboardItems ?? [] {
            let item = NSPasteboardItem()
            for type in obj.types {
                guard let data = obj.data(forType: type), item.setData(data, forType: type) else { return false }
            }
            originals.append(item)
        }
        guard pb.changeCount == previousCount, editor.current() != nil else { return false }
        pb.prepareForNewContents(with: .currentHostOnly)
        let tmp = NSPasteboardItem()
        tmp.setString(text, forType: .string)
        tmp.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        let wrote = pb.writeObjects([tmp])
        let count = pb.changeCount
        let ok = wrote && ((editor.terminal && menuPaste(editor)) || shortcut(9, flags: .maskCommand, to: editor))
        DispatchQueue.main.asyncAfter(deadline: .now() + (editor.terminal ? 1.0 : 0.60)) {
            guard pb.changeCount == count else { return }
            pb.prepareForNewContents(with: .currentHostOnly)
            if !originals.isEmpty { pb.writeObjects(originals) }
        }
        return ok
    }
}

enum Fluid {
    static let id = "com.FluidApp.app"
    static var running: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty }
    static var issue: String? {
        guard running else { return "Open FluidVoice before using this mode." }
        let prefs = UserDefaults(suiteName: id)
        guard ["automatic", "toggle"].contains(prefs?.string(forKey: "HotkeyMode") ?? "") else {
            return "In FluidVoice → Shortcuts, set Press Style to Automatic (Both)."
        }
        guard let data = prefs?.data(forKey: "PrimaryDictationShortcuts"),
              let items = try? JSONSerialization.jsonObject(with: data) as? [[String:Any]],
              items.contains(where: {
                  let codes = $0["modifierKeyCodes"] as? [Int] ?? []
                  return Set(codes) == [56,58] && [56,58].contains($0["keyCode"] as? Int ?? -1)
              }) else { return "Assign left Shift + left Option to Dictation in FluidVoice." }
        guard prefs?.string(forKey: "PreferredInputDeviceUID") == "BlackHole2ch_UID",
              prefs?.string(forKey: "MicrophoneSelectionMode") == "manual" else {
            return "Select BlackHole 2ch as the microphone in FluidVoice."
        }
        return nil
    }
    static func tap() -> Bool {
        guard running, AXIsProcessTrusted(), Keyboard.clear,
              let src = CGEventSource(stateID: .privateState) else { return false }
        let keys: [(CGKeyCode, Bool, CGEventFlags)] = [
            (56, true, .maskShift), (58, true, [.maskShift,.maskAlternate]),
            (58, false, .maskShift), (56, false, [])
        ]
        let events = keys.compactMap { key, down, flags -> CGEvent? in
            guard let event = CGEvent(keyboardEventSource: src, virtualKey: key, keyDown: down) else { return nil }
            event.type = .flagsChanged; event.flags = flags
            return event
        }
        guard events.count == keys.count else { return false }
        events.forEach { $0.post(tap: .cghidEventTap) }
        return true
    }
}
