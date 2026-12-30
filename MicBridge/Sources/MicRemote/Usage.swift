import Foundation
import Combine
import MicLinkCore

enum UsageRange: String, CaseIterable {
    case today = "Today"
    case week = "7 days"
    case month = "30 days"
    case lifetime = "All time"

    var days: Int? {
        switch self {
        case .today: return 1
        case .week: return 7
        case .month: return 30
        case .lifetime: return nil
        }
    }
}

/// Only fixed categories can enter the statistics. The target is the one the user
/// selected for dictation, not proof the destination accepted a paste.
enum UsageTarget: String, CaseIterable {
    case chatGPT = "ChatGPT"
    case claude = "Claude"
    case codex = "Codex"
    case terminal = "Terminal"
    case browser = "Browser"
    case other = "Other apps"
    case collected = "Collect"
    case noField = "No field"

    static func classify(_ bundle: String?, terminal: Bool) -> Self {
        switch bundle {
        case "com.openai.codex": return .codex
        case "com.openai.chat": return .chatGPT
        case "com.anthropic.claudefordesktop": return .claude
        case "com.apple.Safari", "com.google.Chrome", "company.thebrowser.Browser",
             "org.mozilla.firefox", "com.microsoft.edgemac", "com.brave.Browser": return .browser
        default: return terminal ? .terminal : .other
        }
    }
}

struct UsageTotals: Codable, Equatable {
    var dictations = 0
    var words = 0
    var recordingSeconds: TimeInterval = 0
    var wordTimedSeconds: TimeInterval = 0
    var records = 0
    var links = 0
    var powers = 0
    var sends = 0
    var undos = 0
    var targets = [String:Int]()
    var models = [String:Int]()

    var presses: Int { records + links + powers }
    var wordsPerMinute: Int? {
        guard wordTimedSeconds > 0 else { return nil }
        return Int((60 * Double(words) / wordTimedSeconds).rounded())
    }
    var averageSeconds: TimeInterval? {
        dictations == 0 ? nil : recordingSeconds / Double(dictations)
    }

    mutating func add(_ other: Self) {
        dictations += other.dictations
        words += other.words
        recordingSeconds += other.recordingSeconds
        wordTimedSeconds += other.wordTimedSeconds
        records += other.records
        links += other.links
        powers += other.powers
        sends += other.sends
        undos += other.undos
        targets.merge(other.targets, uniquingKeysWith: +)
        models.merge(other.models, uniquingKeysWith: +)
    }
}

struct DayUsage: Identifiable {
    let date: Date
    let totals: UsageTotals
    var id: Date { date }
}

struct UsageSummary {
    let totals: UsageTotals
    let activeDays: Int
    let chart: [DayUsage]
    let firstDay: Date?
}

/// All events are handled on the main thread. Each settings entry is one local
/// calendar day. Recording a button is a constant-size write even after years.
final class UsageStore: ObservableObject {
    static let dayPrefix = "micUsage.v1.day."
    private static let pauseKey = "micUsage.paused"
    private let defaults: UserDefaults
    private let zone: TimeZone
    private let clock: () -> Date
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = zone
        return c
    }
    @Published private(set) var paused: Bool
    @Published private(set) var days: [Int:UsageTotals] = [:]
    private(set) var epoch = 0

    init(defaults: UserDefaults = .standard, zone: TimeZone = .autoupdatingCurrent,
         clock: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.zone = zone
        self.clock = clock
        paused = defaults.bool(forKey: Self.pauseKey)
        let decoder = JSONDecoder()
        for (key, value) in defaults.dictionaryRepresentation() where key.hasPrefix(Self.dayPrefix) {
            guard let day = Int(key.dropFirst(Self.dayPrefix.count)), let data = value as? Data,
                  let row = try? decoder.decode(UsageTotals.self, from: data) else { continue }
            days[day] = row
        }
    }

    func setPaused(_ value: Bool) {
        guard value != paused else { return }
        epoch &+= 1
        paused = value
        defaults.set(value, forKey: Self.pauseKey)
    }

    func reset() {
        epoch &+= 1
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(Self.dayPrefix) {
            defaults.removeObject(forKey: key)
        }
        days = [:]
    }

    // Local YYYYMMDD keys keep the day chosen when an event happened, including
    // when the Mac changes time zones. Never step by fixed 24-hour intervals.
    private func key(_ date: Date, _ c: Calendar) -> Int {
        let p = c.dateComponents([.year, .month, .day], from: date)
        return (p.year ?? 0) * 10000 + (p.month ?? 0) * 100 + (p.day ?? 0)
    }

    private func update(_ body: (inout UsageTotals) -> Void) {
        guard !paused else { return }
        let day = key(clock(), calendar)
        var row = days[day] ?? UsageTotals()
        body(&row)
        guard let data = try? JSONEncoder().encode(row) else { return }
        defaults.set(data, forKey: Self.dayPrefix + String(day))
        days[day] = row
    }

    func button(_ key: MicButton) {
        update { row in
            switch key {
            case .record: row.records += 1
            case .link: row.links += 1
            case .power: row.powers += 1
            }
        }
    }
    func sentShortcut() { update { $0.sends += 1 } }
    func undoShortcut() { update { $0.undos += 1 } }

    /// Use the system word boundaries. Spaces, punctuation and emoji on their
    /// own are not words. No strings leave this call.
    static func wordCount(_ text: String) -> Int {
        var count = 0
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: [.byWords, .substringNotRequired]) {
            _, _, _, _ in count += 1
        }
        return count
    }

    func completed(words: Int?, seconds: TimeInterval, engine: Engine, target: UsageTarget) {
        guard seconds.isFinite, seconds > 0, seconds < 3600 else { return }
        update { row in
            row.dictations += 1
            row.recordingSeconds += seconds
            if let words, words >= 0 {
                row.words += words
                row.wordTimedSeconds += seconds
            }
            row.targets[target.rawValue, default: 0] += 1
            row.models[engine.rawValue, default: 0] += 1
        }
    }

    func summary(_ period: UsageRange) -> UsageSummary {
        let c = calendar
        let today = c.startOfDay(for: clock())
        let last = key(today, c)
        let first = period.days.flatMap { c.date(byAdding: .day, value: 1 - $0, to: today) }
            .map { key($0, c) } ?? 0
        var totals = UsageTotals()
        var active = 0
        var earliest: Int?
        for (day, row) in days where first...last ~= day {
            totals.add(row)
            if row.dictations > 0 { active += 1 }
            earliest = min(earliest ?? day, day)
        }
        let firstDay = earliest.flatMap { c.date(from: DateComponents(year: $0 / 10000, month: $0 / 100 % 100, day: $0 % 100)) }
        // The small chart always shows recent daily activity, with its own
        // explicit time span. All-time totals include days outside the chart.
        let chartCount = period == .month || period == .lifetime ? 30 : 7
        let chart: [DayUsage] = (1-chartCount...0).compactMap { offset in
            guard let day = c.date(byAdding: .day, value: offset, to: today) else { return nil }
            return DayUsage(date: day, totals: days[key(day, c)] ?? UsageTotals())
        }
        return UsageSummary(totals: totals, activeDays: active, chart: chart, firstDay: firstDay)
    }
}

/// One recording can end in a paste, a clipboard draft, a Collect note or an
/// external FluidVoice insertion. Finalize it once, independent of delivery.
struct UsageTake {
    let start: TimeInterval
    let epoch: Int
    let engine: Engine
    let collect: Bool
    private(set) var duration: TimeInterval?

    init?(store: UsageStore, start: TimeInterval, engine: Engine, collect: Bool, practice: Bool) {
        guard !practice, !store.paused else { return nil }
        self.start = start
        self.epoch = store.epoch
        self.engine = engine
        self.collect = collect
    }

    mutating func stop(at end: TimeInterval) {
        if duration == nil { duration = end - start }
    }

    func record(in store: UsageStore, text: String?, target: UsageTarget) {
        guard let duration, store.epoch == epoch, !store.paused else { return }
        store.completed(words: text.map(UsageStore.wordCount), seconds: duration,
                        engine: engine, target: collect ? .collected : target)
    }
}
