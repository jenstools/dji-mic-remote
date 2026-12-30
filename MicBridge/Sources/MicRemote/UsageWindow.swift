import SwiftUI
import AppKit

enum UsageFormat {
    static func time(_ seconds: TimeInterval) -> String {
        if seconds > 0 && seconds < 1 { return "<1s" }
        let s = Int(seconds.rounded())
        if s >= 3600 { return "\(s / 3600)h \(s % 3600 / 60)m" }
        if s >= 60 { return "\(s / 60)m \(s % 60)s" }
        return "\(s)s"
    }
}

private enum ChartMetric: String, CaseIterable {
    case words = "Words"
    case takes = "Dictations"
    func value(_ row: UsageTotals) -> Int { self == .words ? row.words : row.dictations }
}

private struct ActivityChart: View {
    let days: [DayUsage]
    @State private var metric = ChartMetric.words
    @State private var hover: Date?
    @Environment(\.colorScheme) var colors
    private var accent: Color { colors == .dark ? .mint : Color(red: 0.02, green: 0.48, blue: 0.43) }

    var body: some View {
        let peak = days.map { metric.value($0.totals) }.max() ?? 0
        let highlighted = days.first { $0.date == hover } ?? days.last
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text("Last \(days.count) days").font(.headline)
                if let day = highlighted {
                    Text("·  \(day.date.formatted(.dateTime.day().month(.abbreviated)))  ·  \(metric.value(day.totals).formatted())")
                        .foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer()
                Picker("Chart", selection: $metric) {
                    ForEach(ChartMetric.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).frame(width: 166).controlSize(.small)
            }
            HStack(alignment: .bottom, spacing: days.count == 7 ? 8 : 3) {
                ForEach(days) { day in
                    let value = metric.value(day.totals)
                    let selected = day.date == highlighted?.date
                    let width: CGFloat = days.count == 7 ? 32 : 12
                    let height: CGFloat = max(3, 68 * CGFloat(value) / CGFloat(max(1, peak)))
                    VStack(spacing: 6) {
                        ZStack(alignment: .bottom) {
                            RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.055))
                                .frame(width: width, height: 68)
                            RoundedRectangle(cornerRadius: 4)
                                .fill(value == 0 ? Color.primary.opacity(0.09) : accent.opacity(selected ? 1 : 0.53))
                                .frame(width: width, height: height)
                        }
                        if days.count == 7 {
                            Text(day.date.formatted(.dateTime.weekday(.abbreviated)))
                                .font(.caption).foregroundStyle(selected ? .primary : .secondary)
                        }
                    }.frame(maxWidth: .infinity).contentShape(Rectangle())
                        .onHover { inside in
                            if inside { hover = day.date } else if hover == day.date { hover = nil }
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(day.date.formatted(date: .abbreviated, time: .omitted)), \(value) \(metric.rawValue)")
                }
            }
            .overlay {
                if peak == 0 {
                    Text(metric == .words ? "No words recorded in these \(days.count) days" : "No dictations in these \(days.count) days")
                        .font(.callout).foregroundStyle(.secondary).padding(.horizontal, 12).padding(.vertical, 6)
                        .background(.regularMaterial, in: Capsule()).offset(y: days.count == 7 ? -9 : 0)
                        .allowsHitTesting(false)
                }
            }
            if days.count == 30, let start = days.first, let end = days.last {
                HStack {
                    Text(start.date.formatted(.dateTime.day().month(.abbreviated)))
                    Spacer()
                    Text(end.date.formatted(.dateTime.day().month(.abbreviated)))
                }.font(.caption).foregroundStyle(.secondary)
            }
        }
        .onChange(of: days.count) { _ in hover = nil }
    }
}

private struct UsageBreakdown: View {
    let totals: UsageTotals
    @State private var byModel = false
    private var rows: [(String, Int)] {
        let counts = byModel ? totals.models : totals.targets
        return counts.map { ($0.key, $0.value) }.sorted {
            if $0.1 == $1.1 { return $0.0 < $1.0 }
            return $0.1 > $1.1
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Text("Dictations by").font(.headline)
                Picker("Group dictations by", selection: $byModel) {
                    Text("Target").tag(false)
                    Text("Model").tag(true)
                }.labelsHidden().controlSize(.small).frame(width: 96)
            }.frame(height: 22)
            if totals.dictations == 0 {
                Text("Dictate in Use in apps or Collect to see your breakdown here.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .frame(height: 89, alignment: .center)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(rows, id: \.0) { entry in
                            VStack(spacing: 4) {
                                HStack {
                                    Text(entry.0).lineLimit(1)
                                    Spacer()
                                    Text(entry.1.formatted()).fontWeight(.semibold).monospacedDigit()
                                }
                                GeometryReader { geo in
                                    Capsule().fill(Color.primary.opacity(0.09)).overlay(alignment: .leading) {
                                        Capsule().fill(Color.teal)
                                            .frame(width: geo.size.width * CGFloat(entry.1) / CGFloat(max(1, totals.dictations)))
                                    }
                                }.frame(height: 4)
                            }
                        }
                    }.padding(.trailing, 9)
                }.frame(height: 89)
            }
            Text(byModel ? "Selected model, including retries." : "Browser tabs are grouped together.")
                .font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct UsageWindow: View {
    @ObservedObject var store: UsageStore
    @State private var period = UsageRange.week
    @State private var confirmReset = false

    var body: some View {
        TimelineView(.everyMinute) { _ in
            let snapshot = store.summary(period)
            let totals = snapshot.totals
            VStack(alignment: .leading, spacing: 17) {
                HStack {
                    Label("Statistics", systemImage: "chart.bar.fill")
                        .font(.system(size: 21, weight: .bold)).foregroundStyle(.primary)
                    Spacer()
                    Picker("Period", selection: $period) {
                        ForEach(UsageRange.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 284)
                }
                HStack(spacing: 0) {
                    metric("Words", totals.words.formatted(),
                           totals.wordsPerMinute.map { "\($0.formatted()) words/min" } ?? "Local transcripts")
                    separator
                    metric("Dictations", totals.dictations.formatted(),
                           snapshot.activeDays == 1 ? "1 active day" : "\(snapshot.activeDays.formatted()) active days")
                    separator
                    metric("Recording time", UsageFormat.time(totals.recordingSeconds),
                           totals.averageSeconds.map { "\(UsageFormat.time($0)) per take" } ?? "Completed takes")
                }.padding(.vertical, 17)
                    .background(Color(red: 0.07, green: 0.12, blue: 0.16), in: RoundedRectangle(cornerRadius: 15))
                ActivityChart(days: snapshot.chart)
                Divider()
                HStack(alignment: .top, spacing: 21) {
                    UsageBreakdown(totals: totals)
                    Divider().frame(height: 144)
                    VStack(alignment: .leading, spacing: 9) {
                        HStack {
                            Text("Mic buttons").font(.headline)
                            Spacer()
                            Text("\(totals.presses.formatted()) total").foregroundStyle(.secondary)
                        }.frame(height: 22)
                        VStack(spacing: 5) {
                            buttonCount("Record", icon: "record.circle", tint: .red, count: totals.records)
                            buttonCount("Link", icon: "link", tint: .teal, count: totals.links)
                            buttonCount("Power", icon: "power", tint: .orange, count: totals.powers)
                        }.frame(height: 89)
                        Text("Shortcuts   ·   Send \(totals.sends.formatted())   ·   Undo \(totals.undos.formatted())")
                            .font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                Divider()
                HStack {
                    Toggle(isOn: Binding(get: { !store.paused }, set: { store.setPaused(!$0) })) {
                        Text(store.paused ? "Counting paused" : "Count usage on this Mac")
                    }.toggleStyle(.switch).controlSize(.small)
                    Spacer()
                    if period == .lifetime, let date = snapshot.firstDay {
                        Text("Since \(date.formatted(date: .abbreviated, time: .omitted))").font(.caption).foregroundStyle(.secondary)
                    }
                    Button("Reset…") { confirmReset = true }.disabled(store.days.isEmpty)
                        .alert("Reset all usage statistics?", isPresented: $confirmReset) {
                            Button("Cancel", role: .cancel) {}
                            Button("Reset all days", role: .destructive) { store.reset() }
                        } message: {
                            Text("This clears all daily totals on this Mac, including days outside the selected period. Button assignments and dictation settings stay unchanged.")
                        }
                }
                Text("Only daily totals are saved. Practice is excluded. FluidVoice contributes recording time and dictations only. No audio or text is stored in statistics.")
                    .foregroundStyle(.secondary).font(.caption).fixedSize(horizontal: false, vertical: true)
            }.padding(22).frame(width: 544).fixedSize(horizontal: true, vertical: true)
        }
    }

    private var separator: some View {
        Rectangle().fill(Color.white.opacity(0.14)).frame(width: 1, height: 61)
    }

    private func metric(_ title: String, _ amount: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.callout.weight(.medium)).foregroundStyle(Color(red: 0.37, green: 0.92, blue: 0.80))
            Text(amount).font(.system(size: 26, weight: .semibold, design: .rounded)).foregroundStyle(.white)
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            Text(detail).font(.caption).foregroundStyle(.white.opacity(0.7)).lineLimit(1).minimumScaleFactor(0.8)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 15)
    }

    private func buttonCount(_ name: String, icon: String, tint: Color, count: Int) -> some View {
        HStack {
            Image(systemName: icon).foregroundStyle(tint).frame(width: 18)
            Text(name)
            Spacer()
            Text(count.formatted()).monospacedDigit().fontWeight(.semibold)
        }.frame(height: 25)
    }
}
