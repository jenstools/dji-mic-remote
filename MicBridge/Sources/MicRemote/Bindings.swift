import AppKit
import MicLinkCore
import SwiftUI
import Carbon.HIToolbox

enum RemoteAction: String, CaseIterable, Codable {
    case dictate = "Dictate"
    case send = "Send"
    case undo = "Undo"
    case redo = "Redo"
    case newline = "New line"
    case cancel = "Cancel"
    case shortcut = "Shortcut"
    case off = "Off"

    var hint: String {
        switch self {
        case .dictate: return "Start / stop"
        case .send: return "After dictation"
        case .undo: return "⌘Z"
        case .redo: return "⇧⌘Z"
        case .newline: return "⇧ Return"
        case .cancel: return "Stop & discard"
        case .shortcut: return "Set keys…"
        case .off: return "No action"
        }
    }
}

struct Bindings: Codable, Equatable {
    static let storeKey = "customButtonsV1"
    static let buttons: [MicButton] = [.record, .link, .power]
    var actions: [String:RemoteAction] = [:]
    var shortcuts: [String:RecordedShortcut] = [:]
    func action(_ button: MicButton) -> RemoteAction {
        if let configured = actions[button.rawValue] { return configured }
        switch button { case .record: return .dictate; case .link: return .send; case .power: return .undo }
    }
    func label(_ action: RemoteAction) -> String? {
        Self.buttons.first { self.action($0) == action }?.rawValue.capitalized
    }
    static func load() -> Self {
        guard let data = UserDefaults.standard.data(forKey: storeKey),
              let bindings = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return bindings
    }
    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.storeKey) }
    }
}

extension Keyboard {
    // Use the logical Z, including on German QWERTZ layouts.
    static func keyForZ() -> CGKeyCode {
        let input = TISCopyCurrentKeyboardLayoutInputSource().takeRetainedValue()
        guard let raw = TISGetInputSourceProperty(input, kTISPropertyUnicodeKeyLayoutData),
              let bytes = CFDataGetBytePtr(unsafeBitCast(raw, to: CFData.self)) else { return 6 }
        let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
        for key: UInt16 in [6, 16] + Array(0...50) {
            var dead: UInt32 = 0, len = 0
            var chars = [UniChar](repeating: 0, count: 4)
            let result = UCKeyTranslate(layout, key, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                        OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, chars.count, &len, &chars)
            if result == noErr, len == 1, chars[0] == 122 || chars[0] == 90 { return key }
        }
        return 6
    }

    static func custom(_ shortcut: RecordedShortcut) -> Bool {
        guard AXIsProcessTrusted(), clear, shortcut.code < 128, ![36, 76].contains(shortcut.code), let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != getpid(), NSApp.modalWindow == nil else { return false }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        if let focused = Editor.element(ax, kAXFocusedUIElementAttribute),
           (Editor.attr(focused, kAXSubroleAttribute) as? String ?? "").localizedCaseInsensitiveContains("secure") { return false }
        let flags = CGEventFlags(rawValue: shortcut.flags).intersection([.maskShift,.maskControl,.maskCommand,.maskAlternate])
        guard let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: shortcut.code, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: shortcut.code, keyDown: false),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else { return false }
        down.flags = flags; up.flags = flags
        down.post(tap: .cghidEventTap); up.post(tap: .cghidEventTap)
        return true
    }
}

struct BindingEditor: View {
    @ObservedObject var model: Remote
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text("Button assignments").font(.headline)
                Spacer()
                Button("Reset defaults") { model.bindings = Bindings(); model.sendKey = .enter }
                Button("Done") { model.toggleBindings() }.buttonStyle(.borderedProminent)
            }
            Text("Choose a short press for each button. Power still switches the mic off when held. Button actions pause while you edit.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(Bindings.buttons, id: \.self) { key in
                let choice = model.bindings.action(key)
                HStack {
                    Text(key.rawValue.capitalized).font(.system(size: 13, weight: .semibold)).frame(width: 62, alignment: .leading)
                    Picker(key.rawValue.capitalized, selection: Binding(
                        get: { model.bindings.action(key) },
                        set: { model.bindings.actions[key.rawValue] = $0 }
                    )) {
                        ForEach(RemoteAction.allCases, id: \.self) { item in Text(item.rawValue).tag(item) }
                    }.labelsHidden().frame(width: 133)
                    Spacer()
                    if choice == .shortcut {
                        ShortcutRecorder(shortcut: Binding(get: { model.bindings.shortcuts[key.rawValue] },
                                                          set: { model.bindings.shortcuts[key.rawValue] = $0 }))
                    } else {
                        Text(choice == .send ? model.sendKey.rawValue : choice.hint).foregroundStyle(.secondary)
                    }
                }.frame(height: 32).padding(.horizontal, 12).padding(.vertical, 6)
                 .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 10))
            }
            if model.bindings.label(.dictate) == nil {
                Label("Assign Dictate to start and stop voice input.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange).font(.callout)
            }
            Text("Undo and Redo use the focused editor’s history. Sending a message cannot be undone here. A custom shortcut runs in the current app.")
                .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
        }
    }
}
