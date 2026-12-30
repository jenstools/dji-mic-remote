#if canImport(XCTest)
import XCTest
#else
import Foundation

// Run the same assertions on machines with only Command Line Tools.
class XCTestCase {}
func XCTAssertEqual<T: Equatable>(_ a: T, _ b: T, line: UInt = #line) { precondition(a == b, "Mismatch at \(line): \(a) vs \(b)") }
func XCTAssertTrue(_ a: Bool, line: UInt = #line) { precondition(a, "Expected true at \(line)") }
func XCTAssertFalse(_ a: Bool, line: UInt = #line) { precondition(!a, "Expected false at \(line)") }
func XCTAssertThrowsError<T>(_ body: @autoclosure () throws -> T) {
    do { _ = try body(); fatalError("Expected error") } catch { }
}
@main struct Checks {
    static func main() throws {
        let suite = RemoteTests()
        suite.testSequence()
        suite.testDisarm()
        suite.testLinkOnly()
        suite.testManualPowerAndAppFilters()
        try suite.testButtonToIntentWithFramingAndDuplicates()
        suite.testOfflineDemoHasNoLiveTarget()
        try suite.testBattery()
        suite.testRecordKeepsLiveMode()
        suite.testTerminalTargets()
        try suite.testPowerReportRoutesToUndo()
        suite.testPowerUndoInPractice()
        suite.testRemappedDictationAndEditingLock()
        suite.testPracticeEditingActions()
        suite.testPowerAsDictateWithSendOff()
        suite.testCollection()
        suite.testCollectPreservesMode()
        suite.testFastSecondButton()
        suite.testMenuBarVisibility()
        suite.testUsagePersistenceAndPrivacy()
        suite.testUsageWindows()
        suite.testPauseAndReset()
        suite.testUsageModesAndRemapping()
        suite.testUsageLabelsAndClassification()
        print("PASS · 23 control, editor, mapping, protocol, statistics, visibility and battery tests")
    }
}
#endif
import MicLinkCore
@testable import MicRemote

final class RemoteTests: XCTestCase {
    // All settings used to initialize a Remote are injected into the process-only
    // argument domain. Never assign Remote.bindings/engine/sendKey in these tests:
    // those property observers persist settings to the application's domain.
    private func isolatedRemote(_ map: Bindings = Bindings(), preferences: UserDefaults = .standard) -> Remote {
        let defaults = UserDefaults.standard
        let domain = UserDefaults.argumentDomain
        let original = defaults.volatileDomain(forName: domain)
        var temporary = original
        temporary[Bindings.storeKey] = try! JSONEncoder().encode(map)
        temporary["engine"] = Engine.local.rawValue
        temporary["send"] = SendKey.enter.rawValue
        defaults.removeVolatileDomain(forName: domain)
        defaults.setVolatileDomain(temporary, forName: domain)
        defer {
            defaults.removeVolatileDomain(forName: domain)
            defaults.setVolatileDomain(original, forName: domain)
        }
        let model = Remote(usage: UsageStore(defaults: preferences), preferences: preferences)
        XCTAssertEqual(model.bindings, map)
        XCTAssertEqual(model.engine, .local)
        XCTAssertEqual(model.sendKey, .enter)
        return model
    }

    private func withTestSettings(_ body: (UserDefaults) -> Void) {
        let suite = "local.MicRemote.Tests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { fatalError("Missing test settings") }
        defer { defaults.removePersistentDomain(forName: suite) }
        body(defaults)
    }

    func testMenuBarVisibility() {
        withTestSettings { settings in
            let model = isolatedRemote(preferences: settings)
            XCTAssertTrue(model.showInMenuBar)
            var seen: [Bool] = []
            model.onMenuBarVisibility = { seen.append($0) }
            model.setPractice(true)
            model.demo(.record)
            model.showInMenuBar = false
            XCTAssertEqual(model.phase, .listening)
            XCTAssertEqual(seen, [false])
            let reopened = isolatedRemote(preferences: settings)
            XCTAssertFalse(reopened.showInMenuBar)
            reopened.showInMenuBar = true
            XCTAssertTrue(isolatedRemote(preferences: settings).showInMenuBar)
            model.cancel("")
        }
    }

    func testUsagePersistenceAndPrivacy() {
        withTestSettings { settings in
            let usage = UsageStore(defaults: settings)
            var take = UsageTake(store: usage, start: 5, engine: .tiny, collect: false, practice: false)
            take?.stop(at: 8)
            take?.stop(at: 20)
            take?.record(in: usage, text: "Stichprobe Apfelkuchen, heute! Danke.", target: .chatGPT)
            usage.button(.record)
            usage.button(.link)
            usage.button(.power)
            usage.sentShortcut()
            usage.undoShortcut()
            let data = UsageStore(defaults: settings).summary(.today)
            XCTAssertEqual(data.totals.words, 4)
            XCTAssertEqual(data.totals.dictations, 1)
            XCTAssertEqual(data.totals.recordingSeconds, 3)
            XCTAssertEqual(data.totals.wordsPerMinute, 80)
            XCTAssertEqual(data.totals.presses, 3)
            XCTAssertEqual(data.totals.targets, ["ChatGPT": 1])
            XCTAssertEqual(data.totals.models, ["TinyASR · DE": 1])
            XCTAssertEqual(data.totals.sends, 1)
            XCTAssertEqual(data.totals.undos, 1)
            let rows = settings.dictionaryRepresentation().filter { $0.key.hasPrefix(UsageStore.dayPrefix) }
            XCTAssertEqual(rows.count, 1)
            for raw in rows.values {
                let content = String(decoding: raw as! Data, as: UTF8.self)
                XCTAssertFalse(content.contains("Apfelkuchen"))
                XCTAssertFalse(content.contains("Stichprobe"))
            }
        }
    }

    func testUsageWindows() {
        withTestSettings { settings in
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = TimeZone(identifier: "Europe/Berlin")!
            // A spring-forward weekend must not drop or double-count a day.
            let today = cal.date(from: DateComponents(year: 2026, month: 3, day: 31, hour: 0, minute: 5))!
            var time = today
            let usage = UsageStore(defaults: settings, zone: cal.timeZone, clock: { time })
            for offset in [-31, -30, -29, -7, -6, -2, -1, 0] {
                time = cal.date(byAdding: .day, value: offset, to: today)!
                usage.completed(words: 10, seconds: 5, engine: .german, target: .codex)
            }
            usage.completed(words: 30, seconds: 10, engine: .tiny, target: .browser)
            XCTAssertEqual(usage.summary(.today).totals.words, 40)
            XCTAssertEqual(usage.summary(.week).totals.words, 70)
            XCTAssertEqual(usage.summary(.week).activeDays, 4)
            XCTAssertEqual(usage.summary(.month).totals.words, 90)
            XCTAssertEqual(usage.summary(.lifetime).totals.words, 110)
            XCTAssertEqual(usage.summary(.lifetime).totals.targets, ["Codex": 8, "Browser": 1])
            XCTAssertEqual(usage.summary(.week).chart.map { $0.totals.words }, [10,0,0,0,10,10,40])
            XCTAssertEqual(usage.summary(.month).chart.count, 30)
            time = cal.date(byAdding: .day, value: 1, to: today)!
            XCTAssertEqual(usage.summary(.today).totals, UsageTotals())
            XCTAssertEqual(usage.summary(.week).totals.words, 60)
        }
    }

    func testPauseAndReset() {
        withTestSettings { settings in
            let usage = UsageStore(defaults: settings)
            settings.set(false, forKey: Remote.menuBarPreference)
            usage.button(.power)
            var beforePause = UsageTake(store: usage, start: 0, engine: .local, collect: false, practice: false)
            usage.setPaused(true)
            usage.button(.power)
            usage.sentShortcut()
            usage.completed(words: 1, seconds: 1, engine: .local, target: .noField)
            XCTAssertTrue(UsageStore(defaults: settings).paused)
            XCTAssertTrue(UsageTake(store: usage, start: 0, engine: .tiny, collect: false, practice: false) == nil)
            usage.setPaused(false)
            beforePause?.stop(at: 5)
            beforePause?.record(in: usage, text: "Discard this", target: .other)
            XCTAssertEqual(usage.summary(.lifetime).totals, UsageTotals(powers: 1))
            var beforeReset = UsageTake(store: usage, start: 0, engine: .local, collect: false, practice: false)
            beforeReset?.stop(at: 6)
            usage.reset()
            beforeReset?.record(in: usage, text: "Discard this", target: .other)
            XCTAssertTrue(usage.days.isEmpty)
            XCTAssertTrue(UsageStore(defaults: settings).days.isEmpty)
            XCTAssertFalse(settings.object(forKey: Remote.menuBarPreference) as! Bool)
        }
    }

    func testUsageModesAndRemapping() {
        withTestSettings { settings in
            let model = isolatedRemote(Bindings(actions: ["link": .dictate, "record": .off, "power": .undo]), preferences: settings)
            model.hardwareButton(.record)
            model.connected = true
            model.setPractice(true)
            model.hardwareButton(.link)
            model.hardwareButton(.power)
            model.setPractice(false)
            model.toggleBindings()
            model.hardwareButton(.record)
            model.toggleBindings()
            XCTAssertTrue(model.usage.days.isEmpty)
            model.hardwareButton(.record)
            model.screenButton(.record)
            XCTAssertEqual(model.recordCount, 2)
            XCTAssertEqual(model.usage.summary(.today).totals.presses, 1)
            XCTAssertEqual(model.usage.summary(.today).totals.records, 1)
            XCTAssertTrue(UsageTake(store: model.usage, start: 5, engine: .local, collect: false, practice: true) == nil)
            var take = UsageTake(store: model.usage, start: 5, engine: .local, collect: true, practice: false)
            take?.stop(at: 10)
            take?.record(in: model.usage, text: "Ein Satz zum Test.", target: .noField)
            var external = UsageTake(store: model.usage, start: 10, engine: .fluid, collect: false, practice: false)
            external?.stop(at: 20)
            external?.record(in: model.usage, text: nil, target: .terminal)
            let row = model.usage.summary(.today).totals
            XCTAssertEqual(row.targets, ["Collect": 1, "Terminal": 1])
            XCTAssertEqual(row.dictations, 2)
            XCTAssertEqual(row.words, 4)
            XCTAssertEqual(row.wordsPerMinute, 48)
            XCTAssertEqual(row.recordingSeconds, 15)
            XCTAssertEqual(row.averageSeconds, 7.5)
            XCTAssertEqual(row.sends, 0)
        }
    }

    func testUsageLabelsAndClassification() {
        XCTAssertEqual(UsageStore.wordCount("🎤 – !"), 0)
        XCTAssertEqual(UsageStore.wordCount("Grüße aus Köln.\nTest 123"), 5)
        XCTAssertEqual(UsageFormat.time(0), "0s")
        XCTAssertEqual(UsageFormat.time(0.5), "<1s")
        XCTAssertEqual(UsageFormat.time(90), "1m 30s")
        XCTAssertEqual(UsageFormat.time(7200), "2h 0m")
        XCTAssertEqual(UsageTarget.classify("com.openai.codex", terminal: true), .codex)
        XCTAssertEqual(UsageTarget.classify("com.mitchellh.ghostty", terminal: true), .terminal)
        XCTAssertEqual(UsageTarget.classify("com.anthropic.claudefordesktop", terminal: false), .claude)
        XCTAssertEqual(UsageTarget.classify("com.google.Chrome", terminal: false), .browser)
        XCTAssertEqual(UsageTarget.classify("test.unknown.app", terminal: false), .other)
    }
    func testPowerReportRoutesToUndo() throws {
        let map = Bindings()
        XCTAssertEqual(Bindings.buttons.map(map.action), [.dictate, .send, .undo])
        XCTAssertEqual(map.label(.undo), "Power")
        let parser = FrameParser()
        var keys = RemoteKeys()
        var passive = RemoteKeys()
        var actions: [RemoteAction] = []
        for (i, sequence) in [UInt8(3), 3, 2, 4].enumerated() {
            for event in try parser.feed(Data(packet(1, sequence))) {
                guard let frame = event.control else { continue }
                XCTAssertEqual(passive.receive(frame, linkOnly: true, time: Double(i)), nil)
                if let key = keys.receive(frame, linkOnly: false, time: Double(i)) {
                    actions.append(map.action(key))
                }
            }
        }
        XCTAssertEqual(actions, [.undo, .undo])
    }

    func testPowerUndoInPractice() {
        let active = isolatedRemote()
        active.setPractice(true)
        active.demo(.record)
        XCTAssertEqual(active.phase, .listening)
        active.demo(.power)
        XCTAssertEqual(active.phase, .idle)
        XCTAssertTrue(active.draft.isEmpty)

        let review = isolatedRemote()
        review.setPractice(true)
        review.demo(.record)
        Thread.sleep(forTimeInterval: 0.4) // Real button debounce in Remote.press.
        review.demo(.record)
        XCTAssertEqual(review.phase, .review)
        XCTAssertFalse(review.draft.isEmpty)
        review.demo(.power)
        XCTAssertEqual(review.phase, .idle)
        XCTAssertTrue(review.draft.isEmpty)
        XCTAssertTrue(review.notice.contains("Undo"))
    }

    func testRemappedDictationAndEditingLock() {
        let map = Bindings(actions: ["link": .dictate, "record": .send, "power": .cancel])
        let model = isolatedRemote(map)
        XCTAssertEqual(model.dictateLabel, "Link")
        XCTAssertEqual(model.sendLabel, "Record")
        model.setPractice(true)
        model.toggleBindings()
        XCTAssertTrue(model.showBindings)
        for key in Bindings.buttons { model.press(key) }
        XCTAssertEqual(model.phase, .idle)
        XCTAssertEqual(model.lastButton, nil)
        model.toggleBindings()
        model.demo(.link)
        XCTAssertEqual(model.phase, .listening)
        model.toggleBindings()
        XCTAssertFalse(model.showBindings)
        model.demo(.power)
        XCTAssertEqual(model.phase, .idle)
    }

    func testPracticeEditingActions() {
        let shortcut = RecordedShortcut(code: 2, flags: 0xC0000, label: "⌃⌥D")
        for action in [RemoteAction.redo, .newline, .off, .shortcut] {
            let map = Bindings(actions: ["power": action], shortcuts: ["power": shortcut])
            let model = isolatedRemote(map)
            model.setPractice(true)
            model.draft = "Local test draft"
            if action == .shortcut { XCTAssertEqual(model.caption(.power), shortcut.label) }
            model.demo(.power)
            XCTAssertEqual(model.phase, .idle)
            XCTAssertEqual(model.draft, "Local test draft")
            XCTAssertTrue(model.practice)
            XCTAssertTrue(model.notice.localizedCaseInsensitiveContains(action.rawValue))
        }
    }

    func testPowerAsDictateWithSendOff() {
        let model = isolatedRemote(Bindings(actions: ["power": .dictate, "record": .undo, "link": .off]))
        XCTAssertEqual(model.dictateLabel, "Power")
        XCTAssertEqual(model.bindings.label(.send), nil)
        model.setPractice(true)
        model.demo(.power)
        XCTAssertEqual(model.phase, .listening)
        Thread.sleep(forTimeInterval: 0.4)
        model.demo(.power)
        XCTAssertEqual(model.phase, .idle)
        XCTAssertFalse(model.draft.isEmpty)
        model.demo(.link)
        XCTAssertFalse(model.draft.isEmpty)
    }

    func testCollection() {
        var list = Observations()
        list.add("  ")
        XCTAssertFalse(list.canPaste)
        list.add(" Erstes Problem. ")
        list.add("Zweites Problem.")
        XCTAssertEqual(list.text, "1. Erstes Problem.\n2. Zweites Problem.")
        list.undo()
        XCTAssertTrue(list.canRedo)
        XCTAssertEqual(list.text, "1. Erstes Problem.")
        list.redo()
        list.markPasted()
        XCTAssertFalse(list.canPaste)
        list.undo()
        list.add("Drittes Problem.")
        XCTAssertFalse(list.canRedo)
        XCTAssertTrue(list.canPaste)
        XCTAssertEqual(Keyboard.singleLine(list.text), "1. Erstes Problem. 2. Drittes Problem.")
    }

    func testCollectPreservesMode() {
        let model = isolatedRemote()
        model.setCollecting(true)
        XCTAssertTrue(model.collecting)
        XCTAssertFalse(model.practice)
        XCTAssertEqual(model.caption(.link), "Paste list")
        model.press(.link)
        XCTAssertEqual(model.phase, .idle)
        model.press(.record)
        model.setPractice(true)
        XCTAssertFalse(model.practice)
        model.press(.power)
        XCTAssertEqual(model.phase, .idle)
        XCTAssertTrue(model.collecting)
        model.setPractice(true)
        XCTAssertTrue(model.practice)
        XCTAssertFalse(model.collecting)
        model.setCollecting(false)
        XCTAssertFalse(model.practice)
    }

    func testFastSecondButton() {
        var c = Controls()
        XCTAssertEqual(c.press(.record, now: 0, canSend: true), .start)
        XCTAssertEqual(c.press(.record, now: 1, canSend: true), .stop)
        c.inserted(now: 1.14, canSend: true)
        XCTAssertEqual(c.press(.link, now: 1.15, canSend: true), .send)
        XCTAssertEqual(c.press(.link, now: 1.16, canSend: true), .ignore)
    }

    func testBattery() throws {
        func reply(_ value: UInt8, _ sequence: UInt8 = 81, length: Int = 40) -> [UInt8] {
            var c: [UInt8] = [0x55, UInt8(13 + length), 4, 0, 0x3a, 2, sequence, 0, 0x80, 5, 6]
            c[3] = crc8(Array(c.prefix(3)))
            c += [value] + Array(repeating: 0, count: length - 1)
            let sum = crc16(c)
            return c + [UInt8(sum & 255), UInt8(sum >> 8)]
        }
        let query = try MicControlQuery(command: .battery, sequence: 81)
        for pct in [0,1,10,11,20,21,50,100] {
            let frame = reply(UInt8(pct))
            let answer = try query.reply(frame)
            XCTAssertEqual(answer?.first, UInt8(pct))
            let b = Battery(pct)
            XCTAssertEqual(b.title, "\(pct)%")
            XCTAssertEqual(b.level, pct <= 10 ? .critical : pct <= 20 ? .low : .normal)
        }
        XCTAssertEqual(Battery(nil).title,"—")
        XCTAssertEqual(Battery(101).level,.unknown)
        XCTAssertThrowsError(try query.reply(reply(101)))
        XCTAssertThrowsError(try query.reply(reply(28, length: 1)))
        let unrelated = try query.reply(reply(52, 80))
        XCTAssertTrue(unrelated == nil)
        var corrupted = reply(42)
        corrupted[11] = 60
        XCTAssertThrowsError(try query.reply(corrupted))
    }

    func testRecordKeepsLiveMode() {
        let model = isolatedRemote()
        XCTAssertFalse(model.practice)
        model.access = false
        model.setPractice(true)
        model.setPractice(false)
        model.press(.record)
        XCTAssertFalse(model.practice)
        if LocalSpeech.available && model.engine == .local {
            XCTAssertEqual(model.phase, .listening)
            model.setPractice(true)
            XCTAssertFalse(model.practice)
        }
        model.cancel("")
        XCTAssertFalse(model.practice)
    }

    func testTerminalTargets() {
        for app in ["com.apple.Terminal", "com.mitchellh.ghostty", "com.googlecode.iterm2", "dev.warp.Warp-Stable"] {
            XCTAssertTrue(Editor.terminalSurface(bundle: app, role: "AXGroup", subrole: "", hint: "", editable: false))
            XCTAssertFalse(Editor.terminalSurface(bundle: app, role: "AXTextField", subrole: "AXSecureTextField", hint: "", editable: true))
            XCTAssertFalse(Editor.terminalSurface(bundle: app, role: "AXButton", subrole: "", hint: "", editable: false))
        }
        for app in ["com.openai.codex", "com.openai.chat", "com.anthropic.claudefordesktop", "dev.zed.Zed"] {
            XCTAssertFalse(Editor.terminalSurface(bundle: app, role: "AXGroup", subrole: "", hint: "", editable: false))
            XCTAssertTrue(Editor.terminalSurface(bundle: app, role: "AXGroup", subrole: "", hint: "xterm-screen", editable: false))
        }
        XCTAssertFalse(Editor.terminalSurface(bundle: "com.apple.finder", role: "AXWindow", subrole: "", hint: "", editable: false))
        XCTAssertFalse(Editor.terminalSurface(bundle: "com.openai.codex", role: "AXTextArea", subrole: "", hint: "", editable: true))
        XCTAssertTrue(Editor.terminalSurface(bundle: "com.openai.codex", role: "AXTextArea", subrole: "", hint: "xterm-helper-textarea", editable: true))
        XCTAssertEqual(Keyboard.singleLine("Hallo\r\nCodex\tbitte\u{1b}prüfen\u{2028}👍\n"), "Hallo Codex bitte prüfen 👍")
        XCTAssertEqual(Keyboard.singleLine("\r\n\u{0}"), "")
    }

    func testSequence() {
        var c = Controls()
        XCTAssertEqual(c.press(.link, now: 0, canSend: true), .ignore)
        XCTAssertEqual(c.press(.record, now: 1, canSend: true), .start)
        XCTAssertEqual(c.press(.record, now: 1.1, canSend: true), .ignore)
        XCTAssertEqual(c.press(.link, now: 2, canSend: true), .ignore)
        XCTAssertEqual(c.press(.record, now: 3, canSend: true), .stop)
        XCTAssertEqual(c.press(.link, now: 4, canSend: true), .ignore)
        XCTAssertEqual(c.press(.power, now: 5, canSend: true), .ignore)
        c.inserted(now: 6, canSend: true)
        XCTAssertEqual(c.press(.link, now: 6.001, canSend: true), .send)
        XCTAssertEqual(c.press(.link, now: 7, canSend: true), .ignore)
        XCTAssertEqual(c.press(.link, now: 9, canSend: true), .ignore)
    }

    func testDisarm() {
        var c = Controls()
        for i in [0.0, 100, 200] {
            XCTAssertEqual(c.press(.record, now: i, canSend: true), .start)
            XCTAssertEqual(c.press(.record, now: i+1, canSend: true), .stop)
            if i == 0 { c.reset() }
            c.inserted(now: i+2, canSend: i != 100)
            XCTAssertEqual(c.press(.link, now: i+(i == 200 ? 95 : 4), canSend: true), .ignore)
        }
    }

    func testLinkOnly() {
        var c = Controls()
        c.linkOnly = true
        XCTAssertEqual(c.press(.record, now: 0, canSend: true), .ignore)
        XCTAssertEqual(c.press(.link, now: 1, canSend: true), .start)
        XCTAssertEqual(c.press(.link, now: 2, canSend: true), .stop)
        XCTAssertEqual(c.press(.link, now: 3, canSend: true), .ignore)
        c.inserted(now: 4, canSend: true)
        XCTAssertEqual(c.press(.link, now: 5, canSend: true), .send)
        XCTAssertEqual(c.press(.link, now: 6, canSend: true), .start)
        XCTAssertEqual(c.press(.link, now: 7, canSend: true), .stop)
        c.inserted(now: 8, canSend: true)
        XCTAssertEqual(c.press(.link, now: 16.1, canSend: true), .ignore)
        XCTAssertEqual(c.phase, .idle)
    }

    func testManualPowerAndAppFilters() {
        var c = Controls()
        for i in 0..<100 { XCTAssertEqual(c.press(.power, now: Double(i), canSend: true), .ignore) }
        XCTAssertFalse(Editor.eligible(role: "AXTextField", subrole: "AXSecureTextField", editable: true, bundle: "some"))
        XCTAssertTrue(Editor.eligible(role: "AXTextArea", subrole: "", editable: true, bundle: "com.apple.Terminal"))
        XCTAssertFalse(Editor.eligible(role: "AXButton", subrole: "", editable: false, bundle: "some"))
        for bundle in ["com.openai.codex", "com.anthropic.claudefordesktop", "com.google.Chrome", "com.apple.TextEdit"] {
            XCTAssertTrue(Editor.eligible(role: "AXTextArea", subrole: "", editable: true, bundle: bundle))
        }
    }

    private func packet(_ button: UInt8, _ sequence: UInt8) -> [UInt8] {
        var c: [UInt8] = [0x55,16,4,0,0x3a,2,sequence,0,0,4,0x68,0x43,1,button]
        c[3] = crc8(Array(c.prefix(3)))
        let crc = crc16(c)
        return [0xaa,0,16] + c + [UInt8(crc & 255), UInt8(crc >> 8), 0xa5]
    }

    func testButtonToIntentWithFramingAndDuplicates() throws {
        let parser = FrameParser()
        var keys = RemoteKeys(), controls = Controls()
        var intents: [Intent] = []
        for (i,p) in [packet(2,1),packet(2,1),packet(2,2),packet(2,1),packet(3,3)].enumerated() {
            for b in p {
                for env in try parser.feed(Data([b])) {
                    guard let key = keys.receive(env.control!, linkOnly: false, time: Double(i)) else { continue }
                    let action = controls.press(key, now: Double(i), canSend: true)
                    intents.append(action)
                    if action == .stop { controls.inserted(now: Double(i)+0.4, canSend: true) }
                }
            }
        }
        XCTAssertEqual(intents, [.start,.stop,.send])
        var corrupted = packet(3,4)
        corrupted[16] = 2
        XCTAssertThrowsError(try parser.feed(Data(corrupted)))
    }

    func testOfflineDemoHasNoLiveTarget() {
        let model = isolatedRemote()
        XCTAssertFalse(model.practice)
        model.access = false
        model.setPractice(true)
        XCTAssertTrue(model.practice)
        model.setPractice(false)
        XCTAssertFalse(model.practice)
        model.demo(.record)
        XCTAssertEqual(model.phase, .idle)
        model.setPractice(true)
        model.demo(.record)
        XCTAssertEqual(model.phase, .listening)
        model.cancel()
        XCTAssertEqual(model.phase, .idle)
        XCTAssertTrue(model.draft.isEmpty)
    }
}
