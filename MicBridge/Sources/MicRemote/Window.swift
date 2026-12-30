import SwiftUI
import AppKit
import MicLinkCore

struct RemoteWindow: View {
    @ObservedObject var model: Remote
    @State private var confirmClear = false
    var idle: Bool { model.phase == .idle && !model.busy }
    var mint: Color { Color(red: 0.28, green: 0.93, blue: 0.77) }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "waveform").font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(mint).frame(width: 48, height: 48)
                    .background(Color(red: 0.09, green: 0.16, blue: 0.21), in: RoundedRectangle(cornerRadius: 13))
                VStack(alignment: .leading, spacing: 4) {
                    Text("DJI Mic 2").font(.system(size: 22, weight: .bold))
                    HStack(spacing: 5) {
                        Circle().fill(model.connected ? .green : model.busy ? .orange : .secondary).frame(width: 7, height: 7)
                        Text(model.busy ? "Checking connection" : model.connected ? (model.linkOnly ? "Link only" : "Controls ready") : "Disconnected")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if model.connected {
                    let color: Color = model.battery.level == .critical ? .red : model.battery.level == .low ? .orange :
                        model.battery.level == .normal ? .green : .secondary
                    Button { model.refreshBattery() } label: {
                        HStack(spacing: 5) {
                            Image(systemName: model.battery.icon).font(.system(size: 17, weight: .medium))
                            Text(model.battery.title).font(.system(size: 14, weight: .semibold)).monospacedDigit()
                        }.foregroundStyle(color).padding(.horizontal, 10).padding(.vertical, 7)
                         .background(color.opacity(0.13), in: Capsule())
                    }.buttonStyle(.plain)
                    .help(model.batteryDate.map { "Updated \($0.formatted(date: .omitted, time: .standard)). Click to refresh." } ?? "Waiting for battery level. Click to refresh.")
                    .accessibilityLabel("Mic 2 battery \(model.battery.title)")
                }
                Button(model.connected ? "Disconnect" : "Connect Mic 2") {
                    if model.connected { model.disconnect() } else { model.connect() }
                }.buttonStyle(.borderedProminent).controlSize(.large).disabled(model.busy)
            }
            Text(model.status).fixedSize(horizontal: false, vertical: true).foregroundStyle(.secondary)
            HStack(spacing: 11) {
                Button("Bluetooth Settings") { model.openSettings("Bluetooth") }
                if !model.access {
                    Button("Allow Accessibility…") { model.requestAccess() }
                } else {
                    Label("Accessibility allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                }
                Spacer(minLength: 0)
                Toggle("Show in menu bar", isOn: $model.showInMenuBar)
                    .toggleStyle(.switch).controlSize(.small).fixedSize()
                    .help("The remote keeps working when hidden. Click Mic Remote in the Dock to show this switch again.")
            }.buttonStyle(.link)
            if !model.access && !model.practice {
                Label("Allow Accessibility to paste automatically. Until then, use ⌘V after dictation.",
                      systemImage: "lock.fill").foregroundStyle(.orange).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            if model.showBindings {
                BindingEditor(model: model)
            } else {
            HStack {
                Picker("Mode", selection: Binding(
                    get: { model.practice ? 2 : model.collecting ? 1 : 0 },
                    set: { choice in
                        if choice == 2 { model.setPractice(true) }
                        else { model.setCollecting(choice == 1) }
                    })) {
                    Text("Use in apps").tag(0)
                    if !model.linkOnly { Text("Collect").tag(1) }
                    Text("Practice").tag(2)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 290)
                    .disabled(model.busy || model.phase == .listening || model.phase == .processing)
                Spacer()
                if model.connected {
                    Text("Rec \(model.recordCount)  ·  Link \(model.linkCount)  ·  Power \(model.powerCount)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    if !model.linkOnly {
                        control(.record, name: "Record", action: model.caption(.record), icon: "record.circle", tint: .red)
                    }
                    control(.link, name: "Link", action: model.caption(.link), icon: "link", tint: mint)
                    if !model.linkOnly {
                        control(.power, name: "Power", action: model.caption(.power), icon: "power", tint: .orange)
                    }
                }
                if !model.connected && model.practice {
                    Text("Click the buttons for a demo. Hardware testing requires Bluetooth.")
                        .font(.callout).foregroundStyle(.white.opacity(0.7))
                }
                if model.phase == .listening {
                    HStack {
                        Text(String(format: "%d:%02d", model.elapsed/60, model.elapsed%60)).monospacedDigit()
                        ProgressView(value: model.level).tint(mint)
                    }
                }
                Text(model.notice).font(.system(size: 13, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 18, alignment: .leading)
                if model.collecting || !model.draft.isEmpty {
                    let contents = model.collecting ? model.observations.text : model.draft
                    if !contents.isEmpty {
                        ScrollView { Text(contents).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                            .frame(height: 65).padding(9).background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 9))
                        HStack {
                            Button(model.collecting ? "Copy all" : "Copy draft") { model.copyText() }
                            Spacer()
                            if model.collecting {
                                Text("\(model.observations.notes.count) in memory").font(.caption)
                                Button("Clear…") { confirmClear = true }.disabled(!idle)
                                    .confirmationDialog("Clear all collected points?", isPresented: $confirmClear, titleVisibility: .visible) {
                                        Button("Clear all", role: .destructive) { model.clearObservations() }
                                        Button("Cancel", role: .cancel) {}
                                    }
                            }
                        }.buttonStyle(.plain).foregroundStyle(mint)
                    }
                }
            }.foregroundStyle(.white).padding(16)
                .background(Color(red: 0.07, green: 0.12, blue: 0.16), in: RoundedRectangle(cornerRadius: 16))
            HStack {
                Button { model.toggleBindings() } label: { Label("Customize buttons…", systemImage: "slider.horizontal.3") }
                    .disabled(model.busy || model.linkOnly || model.phase == .processing || model.phase == .listening)
                Spacer()
                Button { model.edit(.undo) } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                    .help(model.collecting ? "Remove the last point" : "Undo in the focused editor. During dictation this cancels the recording.")
                Button { model.edit(.redo) } label: { Label("Redo", systemImage: "arrow.uturn.forward") }
                    .disabled(model.phase == .listening || model.phase == .processing || (model.collecting && !model.observations.canRedo))
            }
            HStack {
                Picker("Dictation", selection: $model.engine) {
                    ForEach(Engine.allCases, id: \.self) { Text($0.rawValue) }
                }
                Spacer(minLength: 15)
                if model.collecting {
                    Label("Paste only", systemImage: "list.number").foregroundStyle(.secondary)
                } else {
                Picker("Send", selection: $model.sendKey) {
                    ForEach(SendKey.allCases, id: \.self) { Text($0.rawValue) }
                }
                }
            }.disabled(!idle)
            if let issue = model.engineIssue {
                Label(issue, systemImage: "exclamationmark.triangle").fixedSize(horizontal: false, vertical: true).foregroundStyle(.orange)
            }
            Text(model.collecting ? "Collect keeps a numbered list in memory until cleared or quit. Paste it into the focused field for review. Nothing is sent." : model.dictationHelp)
                .fixedSize(horizontal: false, vertical: true).foregroundStyle(.secondary).font(.callout)
            if !model.connected {
                Text("Connecting may temporarily replace the transmitter’s short-press controls. Disconnect here to restore them.")
                    .fixedSize(horizontal: false, vertical: true).foregroundStyle(.secondary).font(.callout)
            }
            }
            Divider()
            HStack {
                Button { model.onShowStatistics?() } label: {
                    Label("Statistics", systemImage: "chart.bar.fill")
                }
                Button("Quick guide") { if let url = Bundle.main.url(forResource: "Guide", withExtension: "html") { NSWorkspace.shared.open(url) } }
                    .buttonStyle(.link)
                Spacer()
                if model.phase != .idle {
                    Button("Cancel") { model.cancel() }.keyboardShortcut(.cancelAction)
                }
                Button("Hide window") { model.showBindings = false; NSApp.windows.first { $0.title == "Mic Remote" }?.orderOut(nil) }
            }
        }.padding(22).frame(width: 512).fixedSize(horizontal: true, vertical: true)
    }
    func control(_ button: MicButton, name: String, action: String, icon: String, tint: Color) -> some View {
        Button { model.screenButton(button) } label: {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Image(systemName: icon).foregroundStyle(tint).font(.system(size: 16, weight: .medium))
                    Text(name).font(.headline)
                    Spacer(minLength: 0)
                }
                Text(action).font(.callout).foregroundStyle(.white.opacity(0.8)).lineLimit(1).minimumScaleFactor(0.75)
            }.padding(12).contentShape(Rectangle())
                .background(tint.opacity(model.lastButton == button ? 0.3 : 0.085), in: RoundedRectangle(cornerRadius: 11))
                .overlay(RoundedRectangle(cornerRadius: 11).stroke(tint.opacity(model.lastButton == button ? 0.9 : 0.2)))
        }.buttonStyle(.plain).allowsHitTesting(!model.busy && (model.connected || model.practice))
    }
}

final class Delegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        if notification.object as? NSWindow === window { model.showBindings = false }
    }
    let model = Remote()
    var item: NSStatusItem!
    var window: NSWindow!
    private var statisticsWindow: NSPanel?
    var quitting = false
    func applicationDidFinishLaunching(_ notification: Notification) {
        let other = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "local.micremote.desktop")
            .first { $0.processIdentifier != getpid() }
        if let other {
            other.activate(options: [])
            NSApp.terminate(nil)
            return
        }
        let menu = NSMenu()
        let root = NSMenuItem()
        menu.addItem(root)
        let appMenu = NSMenu()
        root.submenu = appMenu
        appMenu.addItem(withTitle: "Show Mic Remote", action: #selector(show), keyEquivalent: "0").target = self
        appMenu.addItem(withTitle: "Statistics", action: #selector(showStatistics), keyEquivalent: "1").target = self
        let visibility = appMenu.addItem(withTitle: "Show in Menu Bar", action: #selector(toggleMenuBar), keyEquivalent: "")
        visibility.target = self
        appMenu.addItem(withTitle: "Hide Window", action: #selector(hide), keyEquivalent: "w").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Mic Remote", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        NSApp.mainMenu = menu
        let edit = NSMenuItem()
        menu.addItem(edit)
        let editMenu = NSMenu(title: "Edit")
        edit.submenu = editMenu
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let m = NSMenu()
        let batteryLine = NSMenuItem(title: "Mic 2 disconnected", action: #selector(refreshBattery), keyEquivalent: "")
        batteryLine.target = self
        m.addItem(batteryLine)
        m.addItem(.separator())
        m.addItem(withTitle: "Show Mic Remote", action: #selector(show), keyEquivalent: "").target = self
        m.addItem(withTitle: "Statistics", action: #selector(showStatistics), keyEquivalent: "").target = self
        model.onShowStatistics = { [weak self] in self?.showStatistics() }
        m.addItem(withTitle: "Undo in active editor", action: #selector(undoInEditor), keyEquivalent: "").target = self
        m.addItem(withTitle: "Redo in active editor", action: #selector(redoInEditor), keyEquivalent: "").target = self
        m.addItem(withTitle: "Cancel current action", action: #selector(reset), keyEquivalent: "").target = self
        m.addItem(withTitle: "Disconnect", action: #selector(stop), keyEquivalent: "").target = self
        m.addItem(.separator())
        m.addItem(withTitle: "Hide menu bar icon", action: #selector(hideMenuBar), keyEquivalent: "").target = self
        m.addItem(withTitle: "Quit Mic Remote", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.menu = m
        model.onMenuBarVisibility = { [weak self, weak visibility] visible in
            guard let self else { return }
            self.item.isVisible = visible
            visibility?.state = visible ? .on : .off
            if visible { self.model.onBadge?(self.model.phase, self.model.connected) }
        }
        model.onMenuBarVisibility?(model.showInMenuBar)
        item.button?.toolTip = "Mic Remote"
        model.onBadge = { [weak self] phase, connected in
            let icon = phase == .listening ? "record.circle.fill" : phase == .processing ? "ellipsis.circle" :
                phase == .review ? "paperplane" : connected ? "waveform" : "mic.slash"
            guard let self, let button = self.item.button else { return }
            let battery = self.model.battery
            let warning = battery.level == .critical || battery.level == .low
            button.image = NSImage(systemSymbolName: icon, accessibilityDescription: "Mic Remote")
            button.imagePosition = .imageLeading
            button.font = .monospacedDigitSystemFont(ofSize: 12, weight: warning ? .bold : .medium)
            button.title = connected ? " " + (warning ? "! " : "") + battery.title : ""
            let time = self.model.batteryDate?.formatted(date: .omitted, time: .standard)
            let label = time.map { "Mic 2  ·  \(battery.title)  ·  \($0)  ↻" } ?? "Mic 2  ·  Battery unavailable  ↻"
            batteryLine.title = connected ? label : "Mic 2 disconnected"
            button.toolTip = connected ? label : "Mic Remote"
            button.setAccessibilityLabel(connected ? "Mic Remote, battery \(battery.title)" : "Mic Remote, disconnected")
        }
        model.onBadge?(.idle, false)
        model.onTerminate = { [weak self] in
            if self?.quitting == true {
                DispatchQueue.main.async { NSApp.reply(toApplicationShouldTerminate: true) }
            }
        }
        model.begin()
        let host = NSHostingController(rootView: RemoteWindow(model: model))
        host.sizingOptions = [.preferredContentSize, .intrinsicContentSize]
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: host.view.fittingSize),
                            styleMask: [.titled, .closable, .miniaturizable, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.hidesOnDeactivate = false
        panel.delegate = self
        panel.becomesKeyOnlyIfNeeded = true
        panel.contentViewController = host
        window = panel
        window.title = "Mic Remote"
        window.isReleasedWhenClosed = false
        window.center()
        show()
    }
    @objc func showStatistics() {
        if let statisticsWindow {
            if statisticsWindow.isMiniaturized { statisticsWindow.deminiaturize(nil) }
            statisticsWindow.orderFrontRegardless()
            return
        }
        // Keep the text editor active. Opening this panel never switches the
        // remote's mode, cancels a recording or clears a pending draft.
        let host = NSHostingController(rootView: UsageWindow(store: model.usage))
        host.sizingOptions = [.preferredContentSize, .intrinsicContentSize]
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: host.view.fittingSize),
                            styleMask: [.titled, .closable, .miniaturizable, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.title = "Mic Remote · Statistics"
        panel.contentViewController = host
        panel.center()
        if let screen = window?.screen?.visibleFrame, window.isVisible {
            let frame = window.frame
            let x = frame.maxX + 14 + panel.frame.width <= screen.maxX
                ? frame.maxX + 14 : frame.minX - 14 - panel.frame.width
            let y = max(screen.minY, min(frame.maxY, screen.maxY) - panel.frame.height)
            if x >= screen.minX { panel.setFrameOrigin(NSPoint(x: x, y: y)) }
        }
        statisticsWindow = panel
        panel.orderFrontRegardless()
    }
    @objc func toggleMenuBar() { model.showInMenuBar.toggle() }
    @objc func hideMenuBar() { model.showInMenuBar = false }
    @objc func refreshBattery() { model.refreshBattery() }
    @objc func undoInEditor() { model.edit(.undo) }
    @objc func redoInEditor() { model.edit(.redo) }
    @objc func reset() { model.cancel() }
    @objc func stop() { if !model.busy { model.disconnect() } }
    @objc func show() {
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.orderFrontRegardless()
    }
    @objc func hide() { model.showBindings = false; window.orderOut(nil) }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return true
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if quitting { return .terminateLater }
        quitting = true
        return model.requestQuit() ? .terminateNow : .terminateLater
    }
}
