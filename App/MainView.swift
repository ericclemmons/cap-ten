import CapCore
import SwiftUI

extension Color {
    static let lit = Color(red: 0.93, green: 0.16, blue: 0.13)
}

struct MainView: View {
    @EnvironmentObject var model: CapModel
    @State private var showSettings = false

    var body: some View {
        VStack(spacing: 0) {
            WeekView()
            Spacer(minLength: 20)
            Dial(remaining: model.remaining, lit: model.engine.phase == .running || model.reconnecting)
                .frame(maxWidth: 310)
                .overlay { DialLabel() }
            Spacer(minLength: 20)
            Text(model.message ?? " ")
                .font(.callout)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 66, alignment: .bottom)
                .padding(.bottom, 16)
            buttons
            footer
        }
        .padding(.horizontal, 24)
        .padding(.top, 16)
        .padding(.bottom, 8)
        .sheet(isPresented: $showSettings) { SettingsView() }
        .confirmationDialog("You already had today's session.", isPresented: $model.askRepeat, titleVisibility: .visible) {
            Button("Start another 10 minutes") { model.start() }
        } message: {
            Text("The cap is meant for one 10-minute session per person per day.")
        }
    }

    @ViewBuilder private var buttons: some View {
        VStack(spacing: 10) {
            if model.reconnecting || model.busy {
                Button("Cancel") { model.cancel() }.buttonStyle(Quiet())
            } else {
                switch model.engine.phase {
                case .running:
                    Button("Pause") { model.pause() }.buttonStyle(Quiet())
                case .paused:
                    Button("End and disconnect") { model.cancel() }.buttonStyle(Quiet())
                    Button("Resume") { model.resume() }.buttonStyle(Solid())
                case .starting, .finishing:
                    Button("Start") {}.buttonStyle(Solid()).disabled(true).opacity(0.35)
                default:
                    if let left = model.engine.unfinished, left < CapProtocol.fullSession, model.engine.phase == .ready {
                        Button("Finish your last \(clock(left))") { model.resume() }.buttonStyle(Quiet())
                        Button("Start a new 10 minutes") { start() }.buttonStyle(Solid())
                    } else if model.doneToday {
                        Button("Run another 10 minutes") { start() }.buttonStyle(Quiet())
                    } else {
                        Button("Start") { start() }.buttonStyle(Solid())
                    }
                }
            }
        }
        .frame(minHeight: 56, alignment: .bottom)
    }

    private func start() { model.startOrAsk() }

    private var footer: some View {
        HStack {
            if let battery = model.battery {
                let live = model.inSession || model.busy
                Label("Cap \(battery.level)%\(live ? "" : ", \(battery.age(from: model.now))")", systemImage: battery.symbol)
                    .foregroundStyle(battery.low ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.secondary))
            }
            Spacer()
            Button { showSettings = true } label: {
                Image(systemName: "gearshape").frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Settings")
        }
        .font(.footnote)
        .padding(.top, 6)
    }
}

func clock(_ seconds: Int) -> String { String(format: "%d:%02d", seconds / 60, seconds % 60) }

/// The last seven days, today ringed.
struct WeekView: View {
    @EnvironmentObject var model: CapModel

    var body: some View {
        HStack(spacing: 0) {
            ForEach((0..<7).reversed(), id: \.self) { ago in
                let day = CapDay.ago(ago, from: model.now)
                VStack(spacing: 9) {
                    Text(day, format: .dateTime.weekday(.narrow)).font(.footnote)
                        .foregroundStyle(ago == 0 ? .primary : .secondary)
                    Circle()
                        .fill(model.did(daysAgo: ago) ? Color.lit : .primary.opacity(0.13))
                        .frame(width: 13, height: 13)
                        .overlay { if ago == 0 { Circle().stroke(.primary.opacity(0.55), lineWidth: 1).padding(-4) } }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\((0..<7).filter { model.did(daysAgo: $0) }.count) of the last 7 days done")
    }
}

/// Sixty lamps, ten seconds each.
struct Dial: View {
    let remaining: Int
    let lit: Bool

    var body: some View {
        Canvas { context, size in
            let done = Int((Double(CapProtocol.fullSession - remaining) / 10).rounded(.down))
            let lamp = size.width * 0.02, radius = size.width / 2 - lamp * 1.6
            for i in 0..<60 {
                let a = Double(i) / 60 * 2 * .pi - .pi / 2
                let c = CGPoint(x: size.width / 2 + cos(a) * radius, y: size.height / 2 + sin(a) * radius)
                let on = i < done, current = lit && i == done
                let r = lamp * (current ? 1.25 : 1) / (on || current ? 1 : 1.35)
                let dot = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
                context.fill(dot, with: .color(on || current ? .lit : .primary.opacity(0.18)))
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

struct DialLabel: View {
    @EnvironmentObject var model: CapModel

    var body: some View {
        VStack(spacing: 4) {
            if model.isDone {
                Text("Done").font(.system(size: 60, weight: .medium))
            } else {
                Text(clock(model.remaining))
                    .font(.system(size: 68, weight: .medium).monospacedDigit())
            }
            Text(status).font(.callout).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).frame(maxWidth: 190)
        }
        .accessibilityElement(children: .combine)
    }

    private var status: String {
        if model.reconnecting { return "Lost the connection. Reconnecting" }
        if model.searching {
            guard let left = model.searchSecondsLeft else { return "Looking for the cap" }
            return "Looking for the cap\nGiving up in \(left)s"
        }
        switch model.engine.phase {
        case .disconnected: return model.doneToday ? "Done for today" : "Put the cap on, then tap Start"
        case .connecting: return "Connecting"
        case .clearing: return "Clearing the last session off the cap"
        case .ready: return "Cap connected"
        case .starting: return "Starting"
        case .running: return "Treatment running"
        case .paused(.user): return "Paused"
        case .paused(.capOff): return "Paused. Put the cap back on"
        case .paused(.tooHot): return "Paused. The cap is cooling down"
        case .finishing: return "Clearing the cap for the next person"
        case .done: return "The cap is free for the next person"
        }
    }
}

struct Solid: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline).foregroundStyle(.white).lineLimit(1)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(Color(red: 0.78, green: 0.1, blue: 0.08), in: RoundedRectangle(cornerRadius: 14))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

struct Quiet: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline).lineLimit(1)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(.primary.opacity(configuration.isPressed ? 0.16 : 0.08), in: RoundedRectangle(cornerRadius: 14))
    }
}

struct SettingsView: View {
    @EnvironmentObject var model: CapModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ShareLink("Share cap log", item: model.log.joined(separator: "\n"))
                    ForEach(Array(model.log.suffix(60).reversed().enumerated()), id: \.offset) { _, line in
                        Text(line).font(.caption2.monospaced())
                    }
                } header: { Text("Cap log") } footer: {
                    Text("Everything said between this device and the cap since the app opened. Cap version \(model.engine.firmware.map(String.init) ?? "unknown").")
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Settings")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        #if os(macOS)
        .frame(width: 380, height: 560)
        #endif
    }
}
