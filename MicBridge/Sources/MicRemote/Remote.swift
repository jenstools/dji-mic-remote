import AppKit
import MicLinkCore
import SwiftUI

struct Battery {
    enum Level { case unknown, normal, low, critical }
    let percent: Int?
    init(_ report: Int?) { percent = report.flatMap { (0...100).contains($0) ? $0 : nil } }
    var level: Level {
        guard let percent else { return .unknown }
        return percent <= 10 ? .critical : percent <= 20 ? .low : .normal
    }
    var title: String { percent.map { "\($0)%" } ?? "—" }
    var icon: String {
        guard let percent else { return "questionmark.circle" }
        let step = percent <= 10 ? 0 : percent <= 35 ? 25 : percent <= 60 ? 50 : percent <= 85 ? 75 : 100
        return "battery.\(step)percent"
    }
}

final class Remote: ObservableObject {
    let usage: UsageStore
    private var usageTake: UsageTake?
    var onShowStatistics: (() -> Void)?

    static let menuBarPreference = "showInMenuBar"
    private let preferences: UserDefaults
    var onMenuBarVisibility: ((Bool) -> Void)?
    @Published var showInMenuBar: Bool {
        didSet {
            guard oldValue != showInMenuBar else { return }
            preferences.set(showInMenuBar, forKey: Self.menuBarPreference)
            onMenuBarVisibility?(showInMenuBar)
        }
    }

    init(usage: UsageStore = UsageStore(), preferences: UserDefaults = .standard) {
        self.usage = usage
        self.preferences = preferences
        showInMenuBar = preferences.object(forKey: Self.menuBarPreference) as? Bool ?? true
    }

    private func countResult(_ text: String?) {
        guard let take = usageTake else { return }
        usageTake = nil
        let destination = target.map { editor in
            UsageTarget.classify(NSRunningApplication(processIdentifier: editor.pid)?.bundleIdentifier,
                                 terminal: editor.terminal)
        } ?? .noField
        take.record(in: usage, text: text, target: destination)
    }

    @Published private(set) var battery = Battery(nil)
    @Published private(set) var batteryDate: Date?
    private var lastWarning = 101
    private var lastBatteryTime = 0.0
    private let batteryHUD = HUD()
    func refreshBattery() { transport?.refreshBattery() }
    private func reportBattery(_ percent: Int?) {
        battery = Battery(percent)
        batteryDate = battery.percent == nil ? nil : Date()
        lastBatteryTime = now
        onBadge?(phase, connected)
        guard connected, let pct = battery.percent else { return }
        if pct > 20 { lastWarning = 101; return }
        let threshold = pct <= 10 ? 10 : 20
        if threshold < lastWarning {
            lastWarning = threshold
            if phase == .idle {
                batteryHUD.show("DJI Mic 2  •  \(pct)% battery remaining", phase: .idle, persist: false)
            }
        }
    }
    @Published var bindings = Bindings.load() {
        didSet { bindings.save() }
    }
    @Published var showBindings = false
    @Published private(set) var powerCount = 0
    private var lastEditKey = -Double.infinity
    var dictateLabel: String { linkOnly ? "Link" : (bindings.label(.dictate) ?? "Dictate") }
    var sendLabel: String { linkOnly ? "Link" : (bindings.label(.send) ?? "Send") }
    func caption(_ key: MicButton) -> String {
        if linkOnly { return phase == .review ? "Send" : phase == .listening ? "Stop" : "Dictate" }
        let action = bindings.action(key)
        if collecting {
            switch action {
            case .send: return "Paste list"
            case .undo: return "Undo point"
            case .redo: return "Redo point"
            case .shortcut, .newline: return "Paused"
            case .dictate: return phase == .listening ? "Save point" : "Add point"
            default: break
            }
        }
        switch action {
        case .shortcut: return bindings.shortcuts[key.rawValue]?.label ?? "Set keys…"
        case .dictate: return phase == .listening ? "Stop" : "Dictate"
        case .send: return sending ? "Send \(sendKey.rawValue)" : "Send off"
        case .undo, .redo: return action.rawValue + " " + action.hint
        default: return action.rawValue
        }
    }
    func toggleBindings() {
        guard !busy, phase == .idle || phase == .review else { return }
        cancel("")
        showBindings.toggle()
        if !showBindings {
            notice = collecting ? collectHint : bindings.label(.dictate) == nil ? "Dictate is unassigned." : "Press \(dictateLabel) to start and stop."
        }
    }

    @Published var connected = false
    @Published var busy = false
    @Published var linkOnly = false
    @Published var access = AXIsProcessTrusted()
    @Published var status = "Connect one transmitter in Bluetooth settings. Its LED should be solid blue."
    @Published var notice = "Connect, then press Record twice to dictate into your app."
    @Published var phase = Phase.idle
    @Published var engine = Engine(rawValue: UserDefaults.standard.string(forKey: "engine") ?? "") ?? .local {
        didSet { UserDefaults.standard.set(engine.rawValue, forKey: "engine"); refresh() }
    }
    @Published var sendKey = SendKey(rawValue: UserDefaults.standard.string(forKey: "send") ?? "") ?? .enter {
        didSet { UserDefaults.standard.set(sendKey.rawValue, forKey: "send") }
    }
    @Published private(set) var practice = false
    @Published var draft = ""
    private var pendingDraft = ""
    @Published private(set) var collecting = false
    @Published private(set) var observations = Observations()
    private var lastBatchPaste = -Double.infinity
    var collectHint: String {
        if observations.notes.isEmpty { return "Press \(dictateLabel) twice per point. Your notes stay here." }
        let count = observations.notes.count
        let how = bindings.label(.send).map { "Focus the destination and press \($0) to paste." } ?? "Use Copy all to transfer."
        return "\(count) collected. \(how)"
    }
    func setCollecting(_ value: Bool) {
        guard !busy, (!value || !linkOnly), !showBindings, phase == .idle || phase == .review else { return }
        cancel("")
        collecting = value
        practice = false
        draft = ""
        notice = value ? collectHint : "Press \(dictateLabel) to dictate into the active app."
        refresh()
    }
    func clearObservations() {
        guard collecting, phase == .idle else { return }
        observations = Observations()
        notice = collectHint
    }
    func copyText() {
        let text = collecting ? observations.text : draft
        guard !text.isEmpty else { return }
        notice = Keyboard.copyFallback(text) ? "Copied. Use ⌘V in your destination." : "Could not copy the draft."
    }
    private func pasteObservations() {
        guard collecting, phase == .idle, !practice, !simulating, now - lastBatchPaste >= 0.6 else { return }
        guard observations.canPaste else {
            display(observations.pasted ? "Already pasted. Use Copy all for another copy." : collectHint)
            return
        }
        guard let editor = Editor.capture(), Keyboard.insert(observations.text, into: editor) else {
            display("Focus a text field and try again, or use Copy all.")
            return
        }
        observations.markPasted()
        lastBatchPaste = now
        display("Paste requested in \(editor.name). Check the draft. No Return sent.")
    }
    var dictationHelp: String {
        if collecting && engine == .fluid { return "Collect uses local Whisper. Your notes stay in memory until cleared or you quit." }
        switch engine {
        case .tiny: return "German only. TinyASR runs on this Mac. If it returns no text, the app tries local Whisper when available."
        case .german: return "Whisper with German selected. Skips language detection. Choose Local Whisper for multilingual input."
        case .local: return "Whisper \(LocalSpeech.modelName) · automatic language detection. Point at a field or place the caret before stopping."
        case .fluid: return "Select BlackHole 2ch and set left ⇧ + ⌥ to Automatic (Both) in FluidVoice. Practice uses local Whisper."
        }
    }
    private var effectiveEngine: Engine { (practice || collecting) && engine == .fluid ? .local : engine }

    @Published var lastButton: MicButton?
    @Published var elapsed = 0
    @Published var level = 0.0
    @Published var engineIssue: String?
    var onTerminate: (() -> Void)?
    var onBadge: ((Phase, Bool) -> Void)?
    var simulating = false
    private var controls = Controls()
    private var transport: MicTransport?
    private let speech = LocalSpeech()
    private var loopback: SystemMicrophone?
    private var samples = [Float]()
    private var target: Editor?
    private var generation = 0
    private var started = 0.0
    private var lastMeter = 0.0
    private var lastRefresh = 0.0
    private var lastFocusCheck = 0.0
    private var waitingForEdit = false
    private var missedFocusRead = false
    @Published private(set) var recordCount = 0
    @Published private(set) var linkCount = 0
    private var fluidActive = false
    private var timer: Timer?
    private var now: Double { ProcessInfo.processInfo.systemUptime }
    private var inPractice: Bool { practice || simulating }
    private var sending: Bool { sendKey != .disabled && (linkOnly || bindings.label(.send) != nil) }
    private let hud = HUD()

    func begin() {
        refresh()
        let clock = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(clock, forMode: .common)
        timer = clock
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(sleep),
            name: NSWorkspace.willSleepNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(sleep),
            name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
    }

    @objc func sleep() { if transport != nil { disconnect() } }
    func refresh() {
        let trusted = AXIsProcessTrusted()
        if access != trusted { access = trusted }
        let issue: String?
        switch effectiveEngine {
        case .local, .german: issue = LocalSpeech.available ? nil : "Whisper CLI or local model missing."
        case .tiny: issue = LocalSpeech.tinyDecoder() != nil ? nil : "TinyASR unavailable. Choose Local Whisper."
        case .fluid: issue = Fluid.issue
        }
        if issue != engineIssue { engineIssue = issue }
    }
    private func tick() {
        if battery.percent != nil && now - lastBatteryTime > 130 { reportBattery(nil) }
        if now - lastRefresh > 2 { lastRefresh = now; refresh() }
        if phase == .listening {
            let sec = Int(now - started)
            if sec != elapsed { elapsed = sec }
            if sec >= 180 { cancel("Three-minute limit reached. Try a shorter passage."); return }
        }
        if phase == .review && now >= controls.deadline { cancel("Send window closed."); return }
        guard !inPractice, let target, phase != .idle, now - lastFocusCheck > 0.35 else { return }
        lastFocusCheck = now
        // For local dictation, resolve the destination on Stop. While decoding,
        // keep the result even if the user switches away before it is ready.
        if effectiveEngine != .fluid && (phase == .listening || (phase == .processing && !waitingForEdit)) { return }
        guard let current = target.current() else {
            // Accessibility can briefly return no focused field while a native editor
            // lays out the inserted text. Never send without a fresh identity match.
            if !missedFocusRead, NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid {
                missedFocusRead = true
                return
            }
            cancel("Focus changed. Remote cancelled.")
            return
        }
        missedFocusRead = false
        if waitingForEdit {
            if current.changed(from: target) {
                completeInsertion(current)
            } else if now - started > (effectiveEngine == .fluid ? 45 : 2.5) {
                cancel("Can’t confirm text insertion. Check the draft and send manually.")
            }
        }
    }

    func connect() {
        guard transport == nil else { return }
        cancel("Waiting for button reports…")
        draft = ""
        busy = true
        status = "Looking for the paired DJI Mic 2…"
        recordCount = 0
        linkCount = 0
        powerCount = 0
        let tx = MicTransport()
        transport = tx
        tx.onStatus = { [weak self, weak tx] message in
            guard let self, self.transport === tx else { return }
            self.status = message
        }
        tx.onReady = { [weak self, weak tx] ready in
            guard let self, let tx, self.transport === tx else { return }
            self.connected = ready
            if ready {
                self.busy = false
                if tx.linkOnly { self.collecting = false }
                self.linkOnly = tx.linkOnly
                self.controls.linkOnly = tx.linkOnly
                self.notice = self.collecting ? self.collectHint : self.practice ? "Practice stays in this window." :
                    "Press \(self.dictateLabel) to dictate. Press it again to paste."
            } else { self.cancel("Remote paused.") }
            self.onBadge?(self.phase, ready)
        }
        tx.onBattery = { [weak self, weak tx] percent in
            guard let self, self.transport === tx, self.connected else { return }
            self.reportBattery(percent)
        }
        tx.onButton = { [weak self, weak tx] button in
            guard let self, self.transport === tx else { return }
            self.hardwareButton(button)
        }
        tx.onSamples = { [weak self, weak tx] frames in
            guard let self, self.transport === tx, self.connected else { return }
            self.receive(frames)
        }
        tx.onClosed = { [weak self, weak tx] in
            guard let self, self.transport === tx else { return }
            self.transport = nil
            self.connected = false
            self.reportBattery(nil)
            self.lastWarning = 101
            self.batteryHUD.hide()
            self.busy = false
            self.cancel("")
            self.notice = "Disconnected. Reconnect to use the remote."
            self.linkOnly = false
            self.controls.linkOnly = false
            self.onTerminate?()
        }
        tx.start()
    }
    func disconnect() {
        guard let transport else { return }
        busy = true
        connected = false
        cancel("Closing the remote…")
        transport.stop()
    }
    func requestQuit() -> Bool {
        guard transport != nil else { cancel(""); return true }
        disconnect()
        return false
    }
    func setPractice(_ value: Bool) {
        guard practice != value, !busy, phase == .idle || phase == .review else { return }
        cancel("")
        collecting = false
        practice = value
        refresh()
        draft = ""
        notice = value ? "Practice stays inside this window." : "Click in a message box, then press \(dictateLabel)."
    }
    func requestAccess() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        openSettings("Privacy_Accessibility")
    }
    func openSettings(_ page: String) {
        let path = page == "Bluetooth" ? "com.apple.BluetoothSettings" : "com.apple.preference.security?\(page)"
        if let url = URL(string: "x-apple.systempreferences:" + path) { NSWorkspace.shared.open(url) }
    }
    private func display(_ message: String, persist: Bool = false) {
        notice = message
        if !inPractice { hud.show(message, phase: phase, persist: persist) }
    }
    private func sync() {
        phase = controls.phase
        onBadge?(phase, connected)
    }
    func cancel(_ message: String = "Cancelled.") {
        generation += 1
        usageTake = nil
        let checkFluid = fluidActive
        fluidActive = false
        transport?.decodeAudio = false
        loopback?.stop(); loopback = nil
        speech.cancel()
        samples = []
        if !pendingDraft.isEmpty { draft = pendingDraft; pendingDraft = "" }
        waitingForEdit = false
        missedFocusRead = false
        controls.reset()
        sync()
        hud.hide()
        target = nil
        elapsed = 0; level = 0
        simulating = false
        if checkFluid {
            display("Audio closed. Check FluidVoice and press Esc if still active.")
        } else if !message.isEmpty { display(message) }
    }

    func hardwareButton(_ button: MicButton) {
        guard connected, !busy else { return }
        switch button {
        case .record: recordCount += 1
        case .link: linkCount += 1
        case .power: powerCount += 1
        }
        if !inPractice && !showBindings { usage.button(button) }
        press(button)
    }
    func screenButton(_ button: MicButton) {
        guard !busy else { return }
        if connected || (collecting && bindings.action(button) != .dictate) { press(button) }
        else if practice { demo(button) }
    }
    func demo(_ button: MicButton) {
        guard !connected, !busy, practice else { return }
        simulating = true
        press(button)
    }
    func edit(_ action: RemoteAction, button: MicButton? = nil) {
        guard !showBindings, !busy, now - lastEditKey > 0.35 else { return }
        lastEditKey = now
        if action == .cancel { cancel("Cancelled."); return }
        if action == .off { if phase == .idle { notice = "This button is off." }; return }
        if phase == .listening || phase == .processing {
            if action == .undo { cancel("Cancelled current dictation.") }
            return
        }
        if collecting {
            switch action {
            case .undo: observations.undo()
            case .redo: observations.redo()
            default: display("Shortcuts are paused in Collect."); return
            }
            display(collectHint)
            return
        }
        let dryRun = inPractice
        if dryRun {
            if action == .undo && !draft.isEmpty { draft = ""; cancel("") }
            notice = "\(action.rawValue) tested in Practice. No shortcut sent."
            return
        }
        guard AXIsProcessTrusted() else { display("Allow Accessibility first."); return }
        let ok: Bool
        let label: String
        if action == .shortcut, let button {
            guard let shortcut = bindings.shortcuts[button.rawValue] else {
                display("Choose a shortcut under Customize."); return
            }
            ok = Keyboard.custom(shortcut)
            label = shortcut.label
        } else {
            guard let editor = Editor.capture() else { display("Focus a text editor first."); return }
            if let target, target.current() == nil { cancel("Editor changed. No shortcut sent."); return }
            switch action {
            case .undo, .redo:
                ok = Keyboard.shortcut(Keyboard.keyForZ(), flags: action == .undo ? .maskCommand : [.maskCommand,.maskShift], to: editor)
            case .newline:
                guard !editor.terminal else { display("New line disabled in terminals."); return }
                ok = Keyboard.shortcut(36, flags: .maskShift, to: editor)
            default: return
            }
            label = action.hint
        }
        if ok && action == .undo { usage.undoShortcut() }
        cancel(ok ? "Pressed \(label)" : "Shortcut blocked. Check the focused editor.")
    }

    func press(_ physical: MicButton) {
        guard !showBindings else { return }
        lastButton = physical
        DispatchQueue.main.asyncAfter(deadline: .now()+0.32) { [weak self] in
            if self?.lastButton == physical { self?.lastButton = nil }
        }
        let button: MicButton
        if linkOnly { button = physical }
        else {
            let action = bindings.action(physical)
            switch action {
            case .dictate: button = .record
            case .send: button = .link
            default: edit(action, button: physical); return
            }
        }
        if collecting && button == .link {
            if phase == .idle { pasteObservations() }
            else { display("Finish this point before pasting.", persist: true) }
            return
        }
        // The text may already be visible between timer ticks. A physical Link press
        // synchronously rechecks the original field and never schedules a future send.
        if button == .link, waitingForEdit, let target, let editor = target.current(),
           editor.changed(from: target) { completeInsertion(editor) }
        let intent = controls.press(button, now: now, canSend: sending)
        sync()
        switch intent {
        case .start: start()
        case .stop: finish()
        case .send:
            if inPractice {
                draft = ""
                simulating = false
                notice = "Send tested. Nothing left this window."
            } else {
                let didPress = target.map { Keyboard.send(sendKey, to: $0) } ?? false
                if didPress { usage.sentShortcut() }
                cancel(didPress ? "Pressed \(sendKey.rawValue)" : "Send blocked. Check the original field.")
            }
        case .ignore:
            if button == .link && phase == .processing {
                display("Still transcribing. Press \(sendLabel) after the draft appears.", persist: true)
            } else if button == .link && phase == .listening {
                display("Listening. Press \(dictateLabel) to finish.", persist: true)
            } else if button == .link && phase == .review {
                display("Check the draft, then press Link again.")
            } else if phase == .idle {
                target = nil
                display(button == .power ? "Power is unassigned." : "Dictate first. No key was sent.")
            }
        }
    }

    private func start() {
        generation += 1
        started = now
        elapsed = 0
        samples = []
        target = nil
        missedFocusRead = false
        draft = ""
        if simulating {
            notice = "Demo listening. Click \(dictateLabel) again to see a sample draft."
            return
        }
        refresh()
        if let engineIssue { cancel(engineIssue); return }
        if !practice && !collecting {
            if engine == .fluid {
                guard access, let editor = Editor.atCursor(), Keyboard.clear else {
                    cancel("Allow Accessibility and focus your text box first."); return
                }
                target = editor
                do {
                    guard let device = try VirtualAudioDevice.find() else {
                        cancel("BlackHole 2ch is unavailable."); return
                    }
                    let out = try SystemMicrophone(device: device)
                    out.failed = { [weak self] _ in self?.cancel("BlackHole connection lost.") }
                    try out.start()
                    loopback = out
                    guard editor.current() != nil, Fluid.tap() else { cancel("Couldn’t trigger FluidVoice."); return }
                    fluidActive = true
                } catch { cancel("Couldn’t open BlackHole 2ch. Try Local Whisper."); return }
            }
        }
        usageTake = UsageTake(store: usage, start: now, engine: effectiveEngine,
                              collect: collecting, practice: inPractice)
        transport?.decodeAudio = true
        if collecting {
            display("Point \(observations.notes.count + 1)  •  \(dictateLabel) to save", persist: true)
            return
        }
        display(practice ? "Listening here. Press \(dictateLabel) to finish." :
                    "Listening  •  \(target?.name ?? "Press \(dictateLabel) to paste")", persist: true)
    }
    func receive(_ frames: [Float]) {
        guard phase == .listening, !simulating else { return }
        if let loopback { loopback.append(frames) }
        else { samples.append(contentsOf: frames) }
        if now - lastMeter > 0.08 && !frames.isEmpty {
            let power = frames.reduce(0.0) { $0 + Double($1 * $1) } / Double(frames.count)
            level = min(1, max(0, (10 * log10(max(power, 1e-8)) + 60) / 58))
            lastMeter = now
        }
    }
    private func finish() {
        usageTake?.stop(at: now)
        transport?.decodeAudio = false
        level = 0
        let id = generation
        if simulating {
            draft = "Can we move tomorrow’s meeting to ten?"
            completeInsertion(nil)
            return
        }
        if !practice && !collecting && effectiveEngine != .fluid { target = Editor.atCursor() }
        if fluidActive {
            guard target?.current() != nil else { cancel("Focus changed. Try again."); return }
            guard Fluid.tap() else { cancel("Check FluidVoice."); return }
            fluidActive = false
            DispatchQueue.main.asyncAfter(deadline: .now()+0.35) { [weak self] in
                guard let self, self.generation == id else { return }
                self.loopback?.stop(); self.loopback = nil
            }
            started = now
            waitingForEdit = true
            display("Waiting for FluidVoice…", persist: true)
            return
        }
        guard samples.count >= 12000 else { cancel("Too little audio. Try a longer phrase."); return }
        display("Transcribing locally…", persist: true)
        let tiny = effectiveEngine == .tiny ? LocalSpeech.tinyDecoder() : nil
        speech.transcribe(samples, tiny: tiny, german: effectiveEngine == .german) { [weak self] result in
            guard let self, self.generation == id, self.phase == .processing else { return }
            switch result {
            case .success(let text):
                self.countResult(text)
                if self.collecting {
                    self.observations.add(text)
                    self.cancel(self.collectHint)
                } else if self.practice {
                    self.draft = text
                    self.completeInsertion(nil)
                } else {
                    guard let target = self.target?.current(), Keyboard.insert(text, into: target) else {
                        self.draft = text
                        let copied = Keyboard.copyFallback(Keyboard.singleLine(text))
                        self.cancel(copied ? (AXIsProcessTrusted() ? "No active text field. Copied for ⌘V." :
                            "Allow Accessibility for automatic paste. Copied for ⌘V.") : "Draft available in Mic Remote.")
                        return
                    }
                    if target.terminal {
                        // Terminal canvases may not publish AX character counts. Never
                        // infer Enter from a paste. Only a separate physical gesture can send.
                        self.completeInsertion(target)
                        return
                    }
                    self.pendingDraft = text
                    self.target = target
                    self.started = self.now
                    self.waitingForEdit = true
                    if let fresh = target.current(), fresh.changed(from: target) {
                        self.completeInsertion(fresh)
                    }
                }
            case .failure(let error): self.cancel(error.localizedDescription)
            }
        }
        samples = []
    }
    private func completeInsertion(_ editor: Editor?) {
        // FluidVoice handles the transcript itself. A confirmed editor change
        // counts as one take, without reading any text from the destination.
        if usageTake?.engine == .fluid { countResult(nil) }
        waitingForEdit = false
        pendingDraft = ""
        controls.inserted(now: now, canSend: sending)
        target = sending ? editor : nil
        sync()
        if !sending { display("Draft ready. Send is off."); return }
        if inPractice { notice = "Review the sample. Press \(sendLabel) to simulate sending." }
        else if linkOnly { display("Link to send  •  8s to cancel by waiting", persist: true) }
        else if editor?.terminal == true { display("Paste requested  •  Check terminal before \(sendLabel)") }
        else { display("Draft ready  •  \(sendLabel) to send") }
    }
}

final class HUD {
    private var panel: NSPanel?
    private var hideTask: DispatchWorkItem?
    func hide() { hideTask?.cancel(); panel?.orderOut(nil) }
    func show(_ message: String, phase: Phase, persist: Bool) {
        guard NSApp != nil else { return }
        hide()
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        let card = NSHostingView(rootView:
            HStack(spacing: 10) {
                Image(systemName: phase == .listening ? "waveform" : phase == .processing ? "ellipsis" : "mic.fill")
                    .foregroundStyle(phase == .listening ? Color.red : Color.mint)
                Text(message).font(.system(size: 14, weight: .medium)).foregroundStyle(.white)
            }.padding(.horizontal, 18).padding(.vertical, 12)
             .background(.black.opacity(0.89), in: Capsule()))
        let win = panel ?? NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                   backing: .buffered, defer: false)
        win.isOpaque = false; win.backgroundColor = .clear
        win.level = .floating; win.ignoresMouseEvents = true
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        win.hidesOnDeactivate = false
        win.contentView = card
        let size = card.fittingSize
        win.setFrame(NSRect(x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.minY + 45,
                            width: size.width, height: size.height), display: true)
        win.orderFrontRegardless()
        panel = win
        if !persist {
            let task = DispatchWorkItem { [weak self] in self?.hide() }
            hideTask = task
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: task)
        }
    }
}
