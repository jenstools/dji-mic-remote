import SwiftUI
import AppKit

struct RecordedShortcut: Codable, Equatable {
    let code: UInt16
    let flags: UInt64
    let label: String

    fileprivate static func chord(_ event: NSEvent) -> RecordedShortcut? {
        let code = event.keyCode
        let modifiers = event.modifierFlags.intersection([.control, .option, .shift, .command])
        let functionKeys: [UInt16] = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109,
                                      103, 111, 105, 107, 113, 106, 64, 79, 80, 90]
        let specials: [UInt16: String] = [36: "↩", 76: "⌤", 49: "Space", 48: "⇥",
                                        123: "←", 124: "→", 125: "↓", 126: "↑",
                                        115: "↖", 119: "↘", 116: "⇞", 121: "⇟"]
        let key: String
        if let index = functionKeys.firstIndex(of: code) {
            key = "F\(index + 1)"
        } else {
            guard !modifiers.intersection([.control, .option, .command]).isEmpty,
                  ![36, 76, 51, 53, 117, 127].contains(code) else { return nil }
            key = specials[code] ?? event.characters(byApplyingModifiers: [])?.uppercased() ?? ""
            guard key.count == 1 || key == "Space",
                  key.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) &&
                                                  $0.properties.generalCategory != .privateUse }) else { return nil }
        }
        // Avoid quit, lock, logout, app switching, closing windows, Spotlight
        // and system capture shortcuts, including their common variants.
        if modifiers.contains(.command) {
            guard ![12, 13, 46, 4, 48, 49, 50].contains(code),
                  !["Q", "W", "M", "H", "`"].contains(key) else { return nil }
            if modifiers.contains(.shift), ["3", "4", "5", "6"].contains(key) { return nil }
        }
        if modifiers.contains(.control), [49, 123, 124, 125, 126].contains(code) { return nil }
        let prefix = [(NSEvent.ModifierFlags.control, "⌃"), (.option, "⌥"),
                      (.shift, "⇧"), (.command, "⌘")]
            .compactMap { modifiers.contains($0.0) ? $0.1 : nil }.joined()
        return RecordedShortcut(code: code, flags: UInt64(modifiers.rawValue), label: prefix + key)
    }
}

struct ShortcutRecorder: View {
    @Binding var shortcut: RecordedShortcut?

    var body: some View {
        Button {
            if let picked = ShortcutPrompt().record() { shortcut = picked }
        } label: {
            Text(shortcut?.label ?? "Set keys…")
                .lineLimit(1).minimumScaleFactor(0.8).frame(width: 92)
        }
        .buttonStyle(.bordered).controlSize(.small).frame(width: 112)
        .help("Click to choose a keyboard shortcut. Escape cancels.")
    }
}

/// A dedicated key window also works when the settings panel is nonactivating.
/// Only key events addressed to this modal panel reach the capture view.
private final class ShortcutPrompt: NSPanel {
    private let input = ShortcutInput(frame: NSRect(x: 0, y: 0, width: 364, height: 142))

    init() {
        super.init(contentRect: input.bounds, styleMask: [.titled], backing: .buffered, defer: false)
        title = "Choose a shortcut"
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        contentView = input
        initialFirstResponder = input
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancelOperation(_:)))
        cancel.frame = NSRect(x: 255, y: 12, width: 92, height: 32)
        input.addSubview(cancel)
    }

    func record() -> RecordedShortcut? {
        NSApp.activate(ignoringOtherApps: true)
        center()
        makeKeyAndOrderFront(nil)
        makeFirstResponder(input)
        defer { orderOut(nil) }
        return NSApp.runModal(for: self) == .OK ? input.choice : nil
    }

    override func cancelOperation(_ sender: Any?) {
        NSApp.stopModal(withCode: .cancel)
    }

    // Command combinations normally go to the app's menu before keyDown.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown, isKeyWindow else { return super.performKeyEquivalent(with: event) }
        input.keyDown(with: event)
        return true
    }
}

private final class ShortcutInput: NSView {
    var choice: RecordedShortcut?
    override var acceptsFirstResponder: Bool { true }
    private let hint = NSTextField(wrappingLabelWithString:
        "Press a shortcut using ⌘, ⌥ or ⌃, or a function key. Use Send for Return. Esc cancels.")

    override init(frame: NSRect) {
        super.init(frame: frame)
        hint.frame = NSRect(x: 22, y: 51, width: 320, height: 70)
        addSubview(hint)
    }

    required init?(coder: NSCoder) { nil }

    override func keyDown(with event: NSEvent) {
        guard !event.isARepeat, let window, NSApp.modalWindow === window else { return }
        guard event.keyCode != 53 else { return window.cancelOperation(nil) }
        guard let chord = RecordedShortcut.chord(event) else {
            hint.stringValue = "That shortcut is unavailable. Try ⌘, ⌥ or ⌃ with another key, or a function key. Esc cancels."
            return
        }
        choice = chord
        NSApp.stopModal(withCode: .OK)
    }
}
