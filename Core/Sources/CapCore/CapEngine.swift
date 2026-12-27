import Foundation

public enum PauseReason: Equatable { case user, capOff, tooHot }

public enum Phase: Equatable {
    case disconnected
    case connecting            // talking to the cap, not usable yet
    case clearing              // the cap is handing over a leftover record
    case ready
    case starting
    case running
    case paused(PauseReason)
    case finishing             // cap said complete, its record is still on the cap
    case done(recordCleared: Bool)
}

public enum Effect: Equatable {
    case write(Data)
    case started(stamp: String?)     // nil when resuming a session already on the cap
    case completed
    case recordCleared(stamp: String, finished: Bool)
    case disconnect
}

/// All cap behaviour, with no Bluetooth and no clock of its own.
///
/// The rule that fixes the two-person bug: a leftover record on the cap is only ever
/// acknowledged and reported. It never changes whether someone is allowed to start.
public struct CapEngine {
    public private(set) var phase: Phase = .disconnected
    public private(set) var battery: Int?
    public private(set) var firmware: Int?
    public private(set) var onHead: Bool?
    public private(set) var notice: String?
    /// Seconds left from an unfinished session found on the cap.
    public private(set) var unfinished: Int?

    private var remainingBase = 0
    private var remainingAt: Date?
    /// The cap already holds some session time. It restarts that by itself whenever it is on a
    /// head, and then ignores a new start time, so a fresh session only resets the length.
    private var overLeftover = false
    private var fellBack = false
    private var sentStamp: String?
    private var restarts = 0
    /// Seconds to ask the cap for. Less than a full session when resuming one.
    private var target = CapProtocol.fullSession
    private var noticeClearsWhenReady = false
    public private(set) var wantsStart = false
    private var ownStamp: String?
    private var ownLeftover: ClosedRange<Int>?
    private var ownsLeftover = false
    /// Start was tapped but the cap was off; begin if it is put on before this time. Putting the
    /// cap on and off again doesn't extend it: an old tap must not light the cap on someone else.
    private var armedUntil: Date?
    private var authSent = false
    private var helloSent = false
    private var loginHeardAt: Date?
    private var stamp: String?
    private var pending: (data: Data, sentAt: Date, tries: Int)?
    private var phaseSince = Date.distantPast
    private var lastRemainingSeen: Int?
    private var recordStamp: String?
    private var recordFinished = false
    private var recordActive = false

    static let retryAfter: TimeInterval = 3, maxTries = 4
    static let idleTimeout: TimeInterval = 90
    static let startTimeout: TimeInterval = 20
    static let recordTimeout: TimeInterval = 12, overdueGrace: TimeInterval = 30

    public init() {}

    public func remaining(at now: Date) -> Int {
        guard phase == .running, let at = remainingAt else { return remainingBase }
        return max(0, remainingBase - Int(now.timeIntervalSince(at)))
    }

    // MARK: Inputs

    /// - Parameter ownLeftover: how much time could be left if the cap still holds the session this
    ///   phone started. Anything else is someone else's, and a new start simply replaces it.
    /// - Parameter ownStamp: start time of this phone's unfinished session. If the cap turns out to
    ///   have finished it, a waiting start is dropped so nobody gets a second dose by accident.
    public mutating func connected(ownLeftover: ClosedRange<Int>? = nil, ownStamp: String? = nil, now: Date) -> [Effect] {
        let keepStart = wantsStart
        self = CapEngine()
        wantsStart = keepStart
        self.ownStamp = ownStamp
        self.ownLeftover = ownLeftover
        enter(.connecting, now)
        // The cap speaks first. Only prompt it if it has said nothing for a second.
        pending = (CapProtocol.hello, now.addingTimeInterval(1 - Self.retryAfter), 0)
        return []
    }

    public mutating func disconnected(now: Date) {
        pending = nil
        recordActive = false
        if case .done = phase { return }   // keep a start tapped while the link was closing
        wantsStart = false
        enter(.disconnected, now)
    }

    /// One tap: starts now, or as soon as the cap is ready.
    public mutating func requestStart(now: Date) -> [Effect] {
        notice = nil
        switch phase {
        case .ready: return beginFresh(now)
        case .disconnected, .connecting, .clearing: wantsStart = true; return []
        case .done: wantsStart = true; return []
        default: return []
        }
    }

    public mutating func cancelStart() { wantsStart = false }

    public mutating func resume(now: Date) -> [Effect] {
        switch phase {
        case .paused: break
        case .ready where unfinished != nil: enter(.starting, now); stamp = nil
        default: return []
        }
        restarts = 0
        target = max(remainingBase, 1)
        notice = nil
        return send(CapProtocol.start, now)
    }

    public mutating func pause(now: Date) -> [Effect] {
        guard phase == .running else { return [] }
        return send(CapProtocol.pause, now)
    }

    public mutating func received(_ data: Data, now: Date) -> [Effect] {
        guard let message = CapMessage(data) else { return [] }
        switch message {
        case let .challenge(challenge, left, status):
            guard phase == .connecting else {
                return phase == .disconnected ? [] : [.write(CapProtocol.authReply(challenge: challenge))]
            }
            if left > 0 { noteUnfinished(left) }
            recordActive = status == 5
            authSent = true
            return send(CapProtocol.authReply(challenge: challenge), now)
        case let .ack(code): return acknowledged(code, now)
        case let .status(code):
            let effects = statusChanged(code, now)
            // A cap that is already running may skip the challenge and just answer the hello.
            return authSent || helloSent ? effects + loggedIn(now) : effects
        case let .remaining(seconds):
            heardAfterLogin(now)
            return remainingReported(seconds, now)
        case let .battery(level):
            heardAfterLogin(now)
            battery = min(level, 100)
        case let .firmware(version):
            heardAfterLogin(now)
            firmware = version
        case let .recordHeader(start):
            recordStamp = start
            recordFinished = false
            beginRecord(now)
            return [.write(CapProtocol.ackRecord)]
        case let .recordRow(completed, left):
            if left == 0 || (completed ?? 0) >= CapProtocol.fullSession - 10 { recordFinished = true }
            beginRecord(now)
        case .recordEnd:
            return endRecord(now)
        case .other: break
        }
        return []
    }

    public mutating func tick(now: Date) -> [Effect] {
        // Whatever goes wrong, never keep resetting the cap's timer.
        if phase == .starting, now.timeIntervalSince(phaseSince) > Self.startTimeout {
            notice = "The cap didn't confirm it started. Take it off, put it back on, then try again."
            stopStarting(now)
            return [.write(CapProtocol.pause)]
        }
        if let p = pending, now.timeIntervalSince(p.sentAt) >= Self.retryAfter {
            if phase == .starting, !fellBack, p.tries == 2, p.data.first == UInt8(ascii: "D") {
                fellBack = true
                // The cap won't take a new start time over a part-finished session. Setting the
                // time directly is how Revian's app corrects it.
                return send(CapProtocol.correctRemaining(target), now)
            }
            if p.tries < Self.maxTries {
                pending = (p.data, now, p.tries + 1)
                if p.data == CapProtocol.hello { helloSent = true }
                return [.write(p.data)]
            }
            pending = nil
            switch phase {
            case .connecting:
                notice = "The cap isn't answering. Take it off, put it back on, then try again."
                return [.disconnect]
            case .starting:
                notice = "The cap didn't start. Take it off, put it back on, then try again."
                stopStarting(now)
            default:
                notice = "The cap didn't respond. Try again."
            }
            return []
        }
        if phase == .connecting, let at = loginHeardAt, now.timeIntervalSince(at) > 1.5 { return loggedIn(now) }
        let waited = now.timeIntervalSince(phaseSince)
        if phase == .ready, let until = armedUntil, now >= until {
            armedUntil = nil
            capNotice("Put the cap on, then tap Start.")
        }
        if phase == .ready, waited > Self.idleTimeout {
            // Connected but doing nothing: let go, so another phone can have the cap.
            return [.disconnect]
        }
        if phase == .clearing, waited > Self.recordTimeout {
            // Never let an old record hold up a new session.
            recordActive = false
            return becomeReady(now)
        }
        if phase == .finishing, waited > Self.recordTimeout {
            recordActive = false
            enter(.done(recordCleared: false), now)
            return [.disconnect]
        }
        if phase == .running, let at = remainingAt,
           now.timeIntervalSince(at) > Double(remainingBase) + Self.overdueGrace {
            remainingBase = 0
            unfinished = nil
            notice = "The timer ran out but the cap never confirmed it finished, so this session wasn't counted."
            enter(.ready, now)
            return [.write(CapProtocol.pause)]
        }
        return []
    }

    // MARK: Internals

    /// A message about the cap's current condition, cleared once it reports it is usable.
    private mutating func capNotice(_ text: String) {
        notice = text
        noticeClearsWhenReady = true
    }

    private mutating func enter(_ p: Phase, _ now: Date) {
        if p != phase { phase = p; phaseSince = now }
    }

    private mutating func send(_ data: Data, _ now: Date) -> [Effect] {
        pending = (data, now, 1)
        return [.write(data)]
    }

    private mutating func beginFresh(_ now: Date, armedUntil deadline: Date? = nil) -> [Effect] {
        wantsStart = false
        armedUntil = deadline
        ownsLeftover = false
        ownLeftover = nil
        overLeftover = overLeftover || unfinished != nil
        fellBack = false
        stamp = nil
        unfinished = nil
        lastRemainingSeen = nil
        remainingBase = CapProtocol.fullSession
        remainingAt = nil
        restarts = 0
        target = CapProtocol.fullSession
        enter(.starting, now)
        return overLeftover ? send(CapProtocol.correctRemaining(target), now) : sendStartTime(now)
    }

    private mutating func sendStartTime(_ now: Date) -> [Effect] {
        let s = CapProtocol.stamp(now)
        sentStamp = s
        return send(Data("D\(s)".utf8), now)
    }

    private mutating func acknowledged(_ code: Int, _ now: Date) -> [Effect] {
        switch code {
        case 7:
            return [.write(CapProtocol.identify)] + loggedIn(now)
        case 3:
            guard phase == .starting else { return [] }
            stamp = sentStamp
            return send(CapProtocol.correctRemaining(target), now)
        case 5:
            guard phase == .starting else { return [] }
            overLeftover = true
            return send(CapProtocol.start, now)
        case 9, 10:
            // The cap wants the start time again.
            overLeftover = false
            // Firmware 71 asks for this once on a normal start.
            guard phase == .starting || isPaused else { return [] }
            enter(.starting, now)
            guard restarts < Self.maxTries else {
                notice = "The cap wouldn't start. Take it off, put it back on, then try again."
                stopStarting(now)
                return []
            }
            restarts += 1
            return sendStartTime(now)
        case 1:
            return confirmStarted(now)
        case 2:
            pending = nil
            // Also when the cap came off at the same moment: it then stays paused when put back on.
            if phase == .running || isPaused { hold(.user, now) }
        case 4:
            pending = nil
            onHead = false
            if phase == .starting { waitForCap(now) } else if isPaused { capNotice("Put the cap on, then tap Resume.") }
        case 6:
            pending = nil
            if phase == .starting { notice = "Press the power button on the cap, then tap Start."; stopStarting(now) }
        default: break
        }
        return []
    }

    private mutating func statusChanged(_ code: Int, _ now: Date) -> [Effect] {
        switch code {
        case 1:
            onHead = true
            if noticeClearsWhenReady { notice = nil }
            // The cap restarts itself when it is put back on.
            if phase == .paused(.capOff) || phase == .paused(.tooHot) { run(now) }
            if phase == .ready, unfinished != nil { unfinished = nil; run(now) }
            if phase == .ready, let until = armedUntil, now < until { return beginFresh(now, armedUntil: until) }
        case 4, 5:
            onHead = false
            if phase == .running { hold(.capOff, now) }
            if phase == .starting { waitForCap(now) }
        case 6:
            capNotice("Unplug the cap from its charger to start.")
            if phase == .running { hold(.capOff, now) }
            if phase == .starting { stopStarting(now) }
        case 3, 7:
            endEarly("The cap's battery is too low. Charge it for about an hour.", now)
        case 8:
            recordActive = false
            if phase == .clearing { return becomeReady(now) }
            if phase == .finishing { enter(.done(recordCleared: false), now); return [.disconnect] }
        case 10:
            if phase == .running { hold(.tooHot, now) }
            else {
                capNotice("The cap is too hot. Take it off and let it cool for 10 minutes.")
                if phase == .starting { stopStarting(now) }
            }
        case 11, 12:
            endEarly("The cap was paused too long and ended the session early.", now)
        case 13:
            // Only a session in progress on this phone can finish here. A replayed "complete"
            // from the previous person must not count for anyone.
            guard phase == .running || isPaused else { return [] }
            pending = nil
            remainingBase = 0
            remainingAt = nil
            unfinished = nil
            overLeftover = false
            enter(.finishing, now)
            return [.completed]
        default: break
        }
        return []
    }

    private mutating func remainingReported(_ seconds: Int, _ now: Date) -> [Effect] {
        if seconds > CapProtocol.fullSession {
            // Known firmware fault: the cap reports an impossible time. Put back what we know.
            let fix = phase == .running ? max(remaining(at: now), 1) : CapProtocol.fullSession
            return [.write(CapProtocol.correctRemaining(fix))]
        }
        let previous = lastRemainingSeen
        lastRemainingSeen = seconds
        switch phase {
        case .running, .paused, .starting:
            guard seconds > 0 else { return [] }
            let movedOn = seconds < remainingBase - 1
            remainingBase = seconds
            remainingAt = phase == .running ? now : nil
            // A cap that was already running never sends "A01", only its new time left.
            if phase == .starting, pending?.data == CapProtocol.start { return confirmStarted(now) }
            if isPaused, movedOn, now.timeIntervalSince(phaseSince) > 2 { run(now) }
        case .connecting, .clearing, .ready:
            guard seconds > 0 else { unfinished = nil; overLeftover = false; remainingBase = 0; return [] }
            noteUnfinished(seconds)
            let countingDown = previous.map { seconds < $0 } ?? false
            if phase == .ready, ownsLeftover, countingDown {
                unfinished = nil
                run(now)
            }
        default: break
        }
        return []
    }

    private mutating func confirmStarted(_ now: Date) -> [Effect] {
        pending = nil
        let isStart = phase == .starting
        guard isStart || phase == .ready || isPaused else { return [] }
        if remainingBase == 0 { remainingBase = unfinished ?? CapProtocol.fullSession }
        unfinished = nil
        run(now)
        return isStart ? [.started(stamp: stamp)] : []
    }

    private mutating func noteUnfinished(_ seconds: Int) {
        guard seconds <= CapProtocol.fullSession else { return }
        overLeftover = true
        if !ownsLeftover { ownsLeftover = ownLeftover?.contains(seconds) ?? false }
        guard ownsLeftover else { return }
        unfinished = seconds
        remainingBase = seconds
    }

    public var isPaused: Bool { if case .paused = phase { return true }; return false }

    private mutating func run(_ now: Date) {
        armedUntil = nil
        remainingAt = now
        notice = nil
        enter(.running, now)
    }

    private mutating func hold(_ reason: PauseReason, _ now: Date) {
        remainingBase = remaining(at: now)
        remainingAt = nil
        enter(.paused(reason), now)
    }

    private mutating func waitForCap(_ now: Date) {
        let until = armedUntil ?? now.addingTimeInterval(Self.idleTimeout)
        stopStarting(now)
        guard now < until else { return capNotice("Put the cap on, then tap Start.") }
        capNotice("Put the cap on and it will start.")
        armedUntil = until
    }

    private mutating func stopStarting(_ now: Date) {
        pending = nil
        armedUntil = nil
        enter(.ready, now)
    }

    private mutating func endEarly(_ message: String, _ now: Date) {
        overLeftover = false
        pending = nil
        notice = message
        noticeClearsWhenReady = false
        if phase == .running || isPaused || phase == .starting {
            remainingBase = 0
            remainingAt = nil
            unfinished = nil
            enter(.ready, now)
        }
    }

    /// Older firmware announces a good login with "A07". Firmware 71 skips that and goes straight to
    /// its readings, ending with an "O" status, so any of those also means the login worked.
    private mutating func loggedIn(_ now: Date) -> [Effect] {
        guard phase == .connecting else { return [] }
        pending = nil
        if recordActive { enter(.clearing, now); return [] }
        return becomeReady(now)
    }

    private mutating func heardAfterLogin(_ now: Date) {
        guard phase == .connecting, authSent, loginHeardAt == nil else { return }
        pending = nil
        loginHeardAt = now
    }

    private mutating func becomeReady(_ now: Date) -> [Effect] {
        enter(.ready, now)
        // Our own session, cap on: the cap has already picked it up again, so carry on with it.
        // Cap off: let the person choose.
        let partial = unfinished.map { $0 < CapProtocol.fullSession } ?? false
        if partial, onHead == true { unfinished = nil; wantsStart = false; run(now); return [] }
        if wantsStart, !partial { return beginFresh(now) }
        wantsStart = false
        return []
    }

    private mutating func beginRecord(_ now: Date) {
        recordActive = true
        if phase == .ready { enter(.clearing, now) }
        else if phase == .clearing || phase == .finishing { phaseSince = now }
    }

    private mutating func endRecord(_ now: Date) -> [Effect] {
        recordActive = false
        var effects: [Effect] = [.write(CapProtocol.ackRecord)]
        if let s = recordStamp { effects.append(.recordCleared(stamp: s, finished: recordFinished)) }
        if recordFinished, let own = ownStamp, own == recordStamp {
            ownStamp = nil
            wantsStart = false
            notice = "The session you started earlier had already finished."
        }
        recordStamp = nil
        if phase == .clearing { effects += becomeReady(now) }
        if phase == .finishing {
            enter(.done(recordCleared: true), now)
            effects.append(.disconnect)
        }
        return effects
    }
}
