import CapCore
import SwiftUI
import UserNotifications
#if os(iOS)
import WidgetKit
#endif

/// A thin shell: feeds taps, Bluetooth and time to `PhoneMachine` and does what it says.
/// Decisions belong in the machine, where the tests can reach them.
@MainActor
final class CapModel: ObservableObject {
    static let shared = CapModel()
    @Published var askRepeat = false
    @Published private var machine: PhoneMachine
    @Published private(set) var searchEnds: Date?
    var searchSecondsLeft: Int? { searchEnds.map { max(0, Int($0.timeIntervalSince(now).rounded(.up))) } }
    @Published private(set) var now = Date()
    @Published private(set) var log: [String] = []
    private static let demo = UserDefaults.standard.bool(forKey: "demo")
    /// Demo history is kept apart from the real one.
    private static let store = demo ? UserDefaults(suiteName: "capten.demo")! : .standard

    private let link: CapLink
    private var timer: Timer?
    private var alertAt: Date?
    /// The log also goes to a file, so it survives the app closing. Restarted once it gets large.
    private let logFile: FileHandle? = {
        guard let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("CapTen") else { return nil }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(demo ? "demo.log" : "cap.log")
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? nil
        if size == nil || size! > 1_000_000 { FileManager.default.createFile(atPath: url.path, contents: nil) }
        let handle = try? FileHandle(forWritingTo: url)
        _ = try? handle?.seekToEnd()
        return handle
    }()

    init() {
        let d = UserDefaults.standard
        link = Self.demo ? DemoLink(speed: max(1, d.integer(forKey: "demoSpeed"))) : BluetoothLink()
        machine = PhoneMachine(sessions: Self.load("sessions") ?? [], open: Self.load("session"))
        link.onEvent = { [weak self] event in MainActor.assumeIsolated { self?.handle(event) } }
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        note("App opened \(Date().formatted(date: .abbreviated, time: .omitted))")
        change { $0.launched(now: self.now) }
        if Self.demo, d.bool(forKey: "demoAuto") { DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.start() } }
    }

    // MARK: What the screen shows

    var engine: CapEngine { machine.engine }
    var searching: Bool { machine.searching }
    var reconnecting: Bool { machine.reconnecting }
    var inSession: Bool { machine.inSession }
    var busy: Bool { machine.busy }
    var isDone: Bool { machine.isDone }
    var message: String? { machine.message }
    var remaining: Int { machine.remaining(at: now) }
    func did(daysAgo: Int) -> Bool { CapDay.did(machine.sessions, on: CapDay.ago(daysAgo, from: now)) }
    var doneToday: Bool { did(daysAgo: 0) }

    /// The last level heard from the cap, kept after it disconnects.
    @Published private(set) var battery: CapBattery? = CapModel.load("battery")

    // MARK: Buttons

    func startOrAsk() {
        now = Date()
        if CapDay.isRepeat(machine.sessions, at: now) { askRepeat = true } else { start() }
    }
    /// From the widget, Siri or the Action button. Never interrupts a session, and asks first if
    /// today's session is already done.
    func startFromOutside() {
        guard !inSession, !busy else { return }
        note("Start requested from outside the app")
        startOrAsk()
    }

    func start() {
        if !Self.demo { UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in } }
        tap(.tapStart, "Start")
    }
    func resume() { tap(.tapResume, "Resume") }
    func pause() { tap(.tapPause, "Pause") }
    func cancel() { tap(.tapEnd, "Cancel or End") }
    private func tap(_ input: PhoneMachine.Input, _ name: String) {
        note("Tapped \(name)")
        now = Date()
        change { $0.handle(input, now: self.now) }
    }

    // MARK: Cap events

    private func handle(_ event: LinkEvent) {
        now = Date()
        switch event {
        case let .searching(until): searchEnds = until
        case .ready:
            searchEnds = nil
            note("Connected")
            change { $0.handle(.linkReady, now: self.now) }
        case let .data(data):
            note("cap  \(Self.describe(data))")
            change { $0.handle(.linkData(data), now: self.now) }
        case .disconnected:
            searchEnds = nil
            note("Disconnected")
            change { $0.handle(.linkDown, now: self.now) }
        case let .failed(text):
            searchEnds = nil
            note(text)
            change { $0.handle(.linkFailed(text), now: self.now) }
        case let .note(text): note(text)
        }
    }

    private func change(_ step: (inout PhoneMachine) -> [PhoneMachine.Command]) {
        var m = machine
        let commands = step(&m)
        m.notes.forEach(note)
        m.notes = []
        if m.sessions != machine.sessions { save(m.sessions, "sessions") }
        if m.open != machine.open { save(m.open, "session") }
        machine = m
        if engine.phase != .disconnected, !isDone, let level = engine.battery,
           level != battery?.level || now.timeIntervalSince(battery?.at ?? .distantPast) > 300 {
            battery = CapBattery(level: level, at: now)
            save(battery, "battery")
        }
        updateAlert()
        for command in commands {
            switch command {
            case .openLink: link.open()
            case .closeLink: searchEnds = nil; link.close()
            case let .write(data):
                note("app  \(Self.describe(data))")
                link.write(data)
            }
        }
        #if os(iOS)
        if UIApplication.shared.isIdleTimerDisabled != inSession { UIApplication.shared.isIdleTimerDisabled = inSession }
        #endif
    }

    private var lastWidget: WidgetState?
    private func updateWidget() {
        #if os(iOS)
        let week = now.addingTimeInterval(-8 * 86400)
        var state = WidgetState(sessions: machine.sessions.filter { $0 > week })
        if engine.phase == .running || reconnecting { state.runningUntil = machine.open?.expectedEnd }
        state.battery = battery
        guard state != lastWidget else { return }
        lastWidget = state
        state.save()
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    private func tick() {
        defer { updateWidget() }
        now = Date()
        change { $0.handle(.tick, now: self.now) }
    }

    // MARK: Alert when time is up, even with the phone locked

    private func updateAlert() {
        // While finishing, leave a due alert alone so it still goes off.
        let end = engine.phase == .running || reconnecting ? machine.open?.expectedEnd : nil
        if end == nil, alertAt == nil || !(engine.phase == .ready || engine.phase == .disconnected || engine.isPaused) { return }
        if let end, let alertAt, abs(end.timeIntervalSince(alertAt)) < 2 { return }
        alertAt = end
        let centre = UNUserNotificationCenter.current()
        centre.removePendingNotificationRequests(withIdentifiers: ["end"])
        guard let end, end > now, !Self.demo else { return }
        let content = UNMutableNotificationContent()
        content.title = "10 minutes are up"
        content.body = "Your session should be finished."
        content.sound = .default
        centre.add(UNNotificationRequest(identifier: "end", content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: end.timeIntervalSince(now), repeats: false)))
    }

    // MARK: Storage and log

    private func save<T: Encodable>(_ value: T, _ key: String) {
        Self.store.set(try? JSONEncoder().encode(value), forKey: key)
    }
    private static func load<T: Decodable>(_ key: String) -> T? {
        Self.store.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }
    private func note(_ text: String) {
        let line = "\(Date().formatted(.dateTime.hour().minute().second())) \(text)"
        log.append(line)
        logFile?.write(Data((line + "\n").utf8))
        if log.count > 600 { log.removeFirst(200) }
    }
    private static func describe(_ d: Data) -> String {
        let hex = d.map { String(format: "%02X", $0) }.joined(separator: " ")
        let text = String(decoding: d.map { (32...126).contains($0) ? $0 : 46 }, as: UTF8.self)
        return "\(text)  [\(hex)]"
    }
}
