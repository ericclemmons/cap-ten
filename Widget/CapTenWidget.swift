import CapCore
import SwiftUI
import WidgetKit

struct Entry: TimelineEntry {
    let date: Date
    let state: WidgetState
    var running: Bool { state.runningUntil.map { $0 > date } ?? false }
    func done(daysAgo: Int = 0) -> Bool {
        CapDay.did(state.sessions, on: CapDay.ago(daysAgo, from: date))
    }
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry { Entry(date: .now, state: WidgetState()) }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) { completion(Entry(date: .now, state: .load())) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let state = WidgetState.load(), now = Date.now
        let newDay = CapDay.nextTurnover(after: now)
        var entries = [Entry(date: now, state: state)]
        if let end = state.runningUntil, end > now, end < newDay { entries.append(Entry(date: end, state: state)) }
        entries.append(Entry(date: newDay, state: state))
        completion(Timeline(entries: entries, policy: .after(newDay)))
    }
}

struct CapTenWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: Entry
    private let lit = Color(red: 0.93, green: 0.16, blue: 0.13)
    private var allDone: Bool { entry.done() }

    var body: some View {
        content
            .widgetURL(entry.running ? WidgetState.openURL : WidgetState.startURL)
            .containerBackground(.background, for: .widget)
    }

    @ViewBuilder private var content: some View {
        if family == .accessoryCircular {
            ZStack {
                AccessoryWidgetBackground()
                // The ring is the cap's battery.
                if let b = entry.state.battery {
                    Circle().trim(from: 0, to: Double(b.level) / 100).stroke(.primary, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .rotationEffect(.degrees(-90)).padding(2)
                }
                if entry.running, let end = entry.state.runningUntil {
                    Text(timerInterval: entry.date...end).font(.caption.monospacedDigit()).multilineTextAlignment(.center)
                } else {
                    Image(systemName: allDone ? "checkmark" : "play.fill").font(.title2)
                }
            }
            .accessibilityLabel((allDone ? "Cap session done today" : "Start cap session") + (entry.state.battery.map { ", cap battery \($0.level) percent" } ?? ""))
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 4) {
                    Text("Cap").font(.headline)
                    Spacer(minLength: 4)
                    if let b = entry.state.battery {
                        Image(systemName: b.symbol).font(.caption)
                        Text("\(b.level)%").font(.subheadline.weight(.semibold).monospacedDigit())
                    }
                }
                .foregroundStyle(entry.state.battery?.low == true ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.primary))
                HStack(spacing: 5) {
                    ForEach((0..<7).reversed(), id: \.self) { ago in
                        Circle().fill(entry.done(daysAgo: ago) ? lit : .primary.opacity(0.15)).frame(width: 9, height: 9)
                    }
                }
                Spacer(minLength: 0)
                if entry.running, let end = entry.state.runningUntil {
                    Text(timerInterval: entry.date...end).font(.title.weight(.medium).monospacedDigit())
                } else if allDone {
                    Label("Done today", systemImage: "checkmark").font(.callout.weight(.semibold))
                } else {
                    Label("Start", systemImage: "play.fill")
                        .font(.headline).foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(Color(red: 0.78, green: 0.1, blue: 0.08), in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

@main
struct CapTenWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "CapTen", provider: Provider()) { CapTenWidgetView(entry: $0) }
            .configurationDisplayName("Cap Ten")
            .description("Start your 10 minutes, see the last seven days and the cap's battery.")
            .supportedFamilies([.systemSmall, .accessoryCircular])
    }
}
