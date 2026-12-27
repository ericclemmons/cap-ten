import Foundation

/// A session this phone started and hasn't seen the end of. Saved, so it survives the app closing.
public struct OpenSession: Codable, Equatable {
    public var stamp: String?
    public var startedAt: Date
    public var expectedEnd: Date
    public var lastHeard: Date
    public var lastRemaining: Int
    /// Still going as far as we know, rather than paused or ended by the person.
    public var running: Bool
}

/// The whole app as one state machine: taps, Bluetooth events and time go in, commands come out.
/// It does no I/O and has no clock, so tests can run two of them against one cap.
public struct PhoneMachine {
    public enum Input {
        case tapStart, tapPause, tapResume, tapEnd
        case linkReady, linkData(Data), linkDown, linkFailed(String)
        case tick
    }
    public enum Command: Equatable { case openLink, closeLink, write(Data) }

    public private(set) var engine = CapEngine()
    public private(set) var searching = false
    public private(set) var reconnecting = false
    public private(set) var problem: String?
    /// When each finished session started.
    public private(set) var sessions: [Date]
    public private(set) var open: OpenSession?
    /// What happened, for the log. The caller empties it.
    public var notes: [String] = []

    private var cancelled = false
    private var doneAt: Date?

    public init(sessions: [Date] = [], open: OpenSession? = nil) {
        self.sessions = sessions
        self.open = open
    }

    // MARK: What to show

    public var inSession: Bool {
        if reconnecting { return true }
        switch engine.phase {
        case .starting, .running, .paused, .finishing: return true
        default: return false
        }
    }
    public var busy: Bool { searching || engine.phase == .connecting || engine.phase == .clearing }
    public var isDone: Bool { if case .done = engine.phase { return !searching }; return false }
    public var message: String? { problem ?? engine.notice }
    public func remaining(at now: Date) -> Int {
        if reconnecting, let open { return min(CapProtocol.fullSession, max(0, Int(open.expectedEnd.timeIntervalSince(now)))) }
        switch engine.phase {
        case .running, .paused: return engine.remaining(at: now)
        case .finishing, .done: return 0
        default: return CapProtocol.fullSession
        }
    }

    // MARK: The machine

    /// Call once when the app opens: picks a running session back up.
    public mutating func launched(now: Date) -> [Command] {
        guard expectRunning(now) else { return [] }
        reconnecting = true
        return [.openLink]
    }

    public mutating func handle(_ input: Input, now: Date) -> [Command] {
        switch input {
        case .tapStart:
            guard !inSession, !searching else { return [] }
            problem = nil
            var out = apply(now) { $0.requestStart(now: now) }
            switch engine.phase {
            case .disconnected, .done: searching = true; out.append(.openLink)
            default: break
            }
            return out
        case .tapPause: return apply(now) { $0.pause(now: now) }
        case .tapResume:
            problem = nil
            return apply(now) { $0.resume(now: now) }
        case .tapEnd:
            // Whatever is left on the cap stays resumable, but its end is no longer ours to count.
            open?.running = false
            open?.stamp = nil
            var out: [Command] = []
            if engine.phase == .running || engine.phase == .starting { out.append(.write(CapProtocol.pause)) }
            let linked = engine.phase != .disconnected
            cancelled = linked
            searching = false
            reconnecting = false
            engine.cancelStart()
            return out + [.closeLink]
        case .linkReady:
            searching = false
            let again = reconnecting
            reconnecting = false
            cancelled = false
            var range: ClosedRange<Int>?
            if let open, stillCertain(open, now) {
                let gone = Int(now.timeIntervalSince(open.lastHeard))
                range = max(1, open.lastRemaining - gone - 5)...max(1, open.lastRemaining + 2)
            }
            wasReconnect = again
            let own = open?.stamp
            return apply(now) { $0.connected(ownLeftover: range, ownStamp: own, now: now) }
        case let .linkData(data):
            return apply(now) { $0.received(data, now: now) }
        case .linkDown: return linkDown(now)
        case let .linkFailed(text):
            engine.cancelStart()
            searching = false
            if reconnecting, expectRunning(now) { return [.openLink] }
            if reconnecting { reconnecting = false; problem = "Lost the cap before the session finished, so it wasn't counted." }
            else { problem = text }
            return []
        case .tick:
            let out = apply(now) { $0.tick(now: now) }
            if engine.phase == .running { open?.lastHeard = now; open?.lastRemaining = engine.remaining(at: now) }
            // Reconnected, but the cap has moved on to someone else: give it back at once.
            if wasReconnect, engine.phase == .ready, engine.unfinished == nil, !engine.wantsStart {
                wasReconnect = false
                return out + [.closeLink]
            }
            // Don't greet tomorrow with today's "Done".
            if isDone, let doneAt, now.timeIntervalSince(doneAt) > 15 * 60 { engine = CapEngine() }
            return out
        }
    }
    private var wasReconnect = false

    private func expectRunning(_ now: Date) -> Bool {
        guard let open, open.running else { return false }
        return now < open.expectedEnd.addingTimeInterval(60)
    }

    private mutating func linkDown(_ now: Date) -> [Command] {
        let wasRunning = engine.phase == .running
        let wasSettingUp = [.connecting, .clearing, .starting].contains(engine.phase)
        let explained = engine.notice != nil || cancelled
        let byChoice = cancelled
        cancelled = false
        engine.disconnected(now: now)
        if engine.wantsStart {           // Start was tapped while the old link was closing
            searching = true
            return [.openLink]
        }
        if !byChoice, wasRunning || reconnecting, expectRunning(now) {
            reconnecting = true
            return [.openLink]
        }
        reconnecting = false
        if searching {
            searching = false
            problem = "The connection to the cap dropped. Tap Start to try again."
        } else if wasSettingUp, !explained {
            problem = "The cap dropped the connection before the session started. Tap Start to try again."
        }
        return []
    }

    private mutating func apply(_ now: Date, _ change: (inout CapEngine) -> [Effect]) -> [Command] {
        let before = engine.phase
        var out: [Command] = []
        for effect in change(&engine) {
            switch effect {
            case let .write(data): out.append(.write(data))
            case .disconnect: out.append(.closeLink)
            case let .started(stamp):
                wasReconnect = false
                let left = engine.remaining(at: now)
                open = OpenSession(stamp: stamp, startedAt: now, expectedEnd: now.addingTimeInterval(Double(left)),
                                   lastHeard: now, lastRemaining: left, running: true)
            case .completed: count()
            case let .recordCleared(stamp, finished): recordCleared(stamp, finished, now)
            }
        }
        if engine.phase != before {
            notes.append("State: \(engine.phase)")
            if case .done = engine.phase { doneAt = now }
        }
        if engine.phase == .running, open != nil {
            open?.running = true
            open?.lastHeard = now
            open?.lastRemaining = engine.remaining(at: now)
            let end = now.addingTimeInterval(Double(engine.remaining(at: now)))
            if abs(end.timeIntervalSince(open!.expectedEnd)) > 2 { open?.expectedEnd = end }
        } else if case .paused = engine.phase {
            open?.running = false
            open?.lastHeard = now
            open?.lastRemaining = engine.remaining(at: now)
        }
        return out
    }

    /// What is on the cap can only be ours if nobody had time to finish our session and get as far
    /// into theirs. That takes at least a full session (less a few seconds of slack).
    private func stillCertain(_ open: OpenSession, _ now: Date) -> Bool {
        now.timeIntervalSince(open.lastHeard) < Double(CapProtocol.fullSession - 10)
    }

    private mutating func count() {
        guard let open else { return }
        sessions.append(open.startedAt)
        self.open = nil
    }

    private mutating func recordCleared(_ stamp: String, _ finished: Bool, _ now: Date) {
        guard let open, open.stamp == stamp else {
            notes.append("Cleared the cap's record (start time \(stamp)). It changes nobody's count.")
            return
        }
        // The cap keeps the first person's start time if someone takes over half way. But a takeover
        // needs a full session after we lost touch, so before then the finish can only be ours.
        let certain = stillCertain(open, now)
        notes.append("Cap returned this phone's session. Finished \(finished), certain \(certain)")
        if finished, certain { count() } else { self.open = nil }
    }
}
