import AppKit
import SwiftUI

/// What the island is showing right now.
enum IslandMode: Equatable {
    case closed
    /// Task list. `asking` means the app opened it itself and waits for an answer.
    case tasks(asking: Bool)
    case away(since: Date, gap: TimeInterval, taskID: UUID)
    case stillWorking
    case reportReady

    var isPrompt: Bool {
        switch self {
        case .closed, .tasks(asking: false): return false
        default: return true
        }
    }
}

final class AppModel: ObservableObject {
    @Published private(set) var log: TimeLog
    @Published private(set) var now = Date()
    @Published private(set) var mode: IslandMode = .closed
    @Published var draft = ""
    @Published var focusRequest = 0
    @Published private(set) var saveFailed = false

    var openReport: () -> Void = {}

    private let file: LogFile
    private var timer: Timer?
    private var lastTick = Date()
    private var returnedAt = Date()
    private var nextAskAt = Date.distantPast
    private var confirmedAt = Date()
    private var isLocked = false
    private var isAsleep = false

    static let idleLimit: TimeInterval = 10 * 60
    static let askAgainAfter: TimeInterval = 60 * 60
    static let afterStopQuiet: TimeInterval = 15 * 60
    static let stillCheckAfter: TimeInterval = 2 * 60 * 60
    private static let reportPromptKey = "reportPromptedWeek"

    init(file: LogFile) {
        self.file = file
        self.log = file.load()
    }

    var runningTask: WorkTask? { log.running.flatMap { log.task($0.taskID) } }
    var elapsed: TimeInterval { log.running.map { now.timeIntervalSince($0.start) } ?? 0 }

    func todaySeconds(_ id: UUID) -> TimeInterval {
        log.seconds(for: id, in: Week.today(now), now: now)
    }

    var todayTotal: TimeInterval { log.tasks.reduce(0) { $0 + todaySeconds($1.id) } }

    var filteredTasks: [WorkTask] {
        let q = draft.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? log.recentTasks : log.recentTasks.filter { $0.name.localizedCaseInsensitiveContains(q) }
    }

    /**------------------------------------------------------------
     * Lifecycle
     *------------------------------------------------------------*/
    func launch() {
        // The app was quit or the Mac lost power with the timer on: stop at the last known moment.
        if let r = log.running {
            mutate { $0.leave(at: $0.lastSeen ?? r.start) }
        }
        userReturned()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        observeSystem()
    }

    private func observeSystem() {
        let ws = NSWorkspace.shared.notificationCenter
        let dn = DistributedNotificationCenter.default()
        func watch(_ center: NotificationCenter, _ name: Notification.Name, _ action: @escaping (AppModel) -> Void) {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self.map(action) }
        }
        watch(ws, NSWorkspace.willSleepNotification) { $0.isAsleep = true; $0.userLeft(at: Date()) }
        watch(ws, NSWorkspace.screensDidSleepNotification) { $0.isAsleep = true; $0.userLeft(at: Date()) }
        watch(ws, NSWorkspace.didWakeNotification) { $0.isAsleep = false; $0.returnIfPresent() }
        watch(ws, NSWorkspace.screensDidWakeNotification) { $0.isAsleep = false; $0.returnIfPresent() }
        watch(ws, NSWorkspace.sessionDidResignActiveNotification) { $0.isLocked = true; $0.userLeft(at: Date()) }
        watch(ws, NSWorkspace.sessionDidBecomeActiveNotification) { $0.isLocked = false; $0.returnIfPresent() }
        watch(dn, .init("com.apple.screenIsLocked")) { $0.isLocked = true; $0.userLeft(at: Date()) }
        watch(dn, .init("com.apple.screenIsUnlocked")) { $0.isLocked = false; $0.isAsleep = false; $0.returnIfPresent() }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            self?.mutate { if $0.running != nil { $0.lastSeen = Date() } }
        }
    }

    private static var idleSeconds: TimeInterval {
        // ~0 is "any input event".
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    private func tick() {
        let date = Date()
        let gap = date.timeIntervalSince(lastTick)
        lastTick = date
        now = date
        guard !isLocked, !isAsleep else { return }
        let idle = Self.idleSeconds

        // A sleep the system did not announce.
        if gap > 2 * 60, log.running != nil {
            userLeft(at: date.addingTimeInterval(-gap))
        }
        if log.running != nil, idle >= Self.idleLimit {
            userLeft(at: date.addingTimeInterval(-idle))
            return
        }
        // Back at the keyboard and the question about the gap is not on screen yet.
        // An unanswered question that has grown too old is evaluated again.
        if let away = log.away, idle < 5, !isShowingAway || date.timeIntervalSince(away.since) > TimeLog.askLimit {
            userReturned()
            return
        }
        if let seen = log.lastSeen, log.running != nil, date.timeIntervalSince(seen) >= 30 {
            mutate { $0.lastSeen = date }
        }
        if idle < 60 { remind(at: date) }
    }

    private var isShowingAway: Bool {
        if case .away = mode { return true }
        return false
    }

    private func userLeft(at date: Date) {
        guard log.running != nil else { return }
        mutate { $0.leave(at: date) }
        set(.closed)
    }

    private func returnIfPresent() {
        guard !isLocked, !isAsleep else { return }
        lastTick = Date()
        userReturned()
    }

    private func userReturned() {
        let date = Date()
        now = date
        returnedAt = date
        var outcome = ReturnOutcome.nothing
        mutate { outcome = $0.comeBack(now: date) }
        switch outcome {
        case .resumed:
            set(.closed)
        case .ask(let a, let gap):
            set(.away(since: a.since, gap: gap, taskID: a.taskID))
        case .expired, .nothing:
            if isShowingAway { set(.closed) }
            if log.running == nil, date >= nextAskAt { ask(at: date) }
        }
    }

    private func remind(at date: Date) {
        guard !mode.isPrompt, mode == .closed else { return }
        if log.running == nil, log.away == nil, date >= nextAskAt {
            ask(at: date)
        } else if log.running != nil, date.timeIntervalSince(confirmedAt) >= Self.stillCheckAfter {
            set(.stillWorking)
        } else if isReportDue(date) {
            UserDefaults.standard.set(Week.containing(date).start.timeIntervalSince1970, forKey: Self.reportPromptKey)
            set(.reportReady)
        }
    }

    private func isReportDue(_ date: Date) -> Bool {
        let c = Week.calendar.dateComponents([.weekday, .hour], from: date)
        let week = Week.containing(date)
        return c.weekday == 6 && (c.hour ?? 0) >= 17
            && UserDefaults.standard.double(forKey: Self.reportPromptKey) != week.start.timeIntervalSince1970
            && !log.report(week: week, now: date).isEmpty
    }

    private func ask(at date: Date) {
        nextAskAt = date.addingTimeInterval(Self.askAgainAfter)
        set(.tasks(asking: true))
    }

    /**------------------------------------------------------------
     * Actions
     *------------------------------------------------------------*/
    func set(_ new: IslandMode) {
        guard new != mode else { return }
        if new == .closed { draft = "" }
        mode = new
    }

    func start(_ id: UUID) {
        now = Date()
        mutate { $0.start(id, now: now) }
        confirmedAt = now
        draft = ""
        set(.closed)
    }

    func submitDraft() {
        let q = draft.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        var id: UUID?
        mutate { id = $0.addTask(named: q, now: Date()) }
        if let id { start(id) }
    }

    func stop() {
        now = Date()
        mutate { $0.stop(now: now) }
        nextAskAt = now.addingTimeInterval(Self.afterStopQuiet)
        set(.closed)
    }

    func countAway() {
        mutate { $0.countAway(now: Date()) }
        confirmedAt = Date()
        set(.closed)
    }

    func skipAway() {
        mutate { $0.skipAway(now: returnedAt) }
        confirmedAt = Date()
        set(.closed)
    }

    /// The gap is not counted; the task list stays open for the next choice.
    func chooseAnother() {
        mutate { $0.stop(now: Date()) }
        nextAskAt = Date().addingTimeInterval(Self.askAgainAfter)
        set(.tasks(asking: true))
    }

    func confirmStillWorking() {
        confirmedAt = Date()
        set(.closed)
    }

    func notNow() {
        nextAskAt = Date().addingTimeInterval(Self.askAgainAfter)
        if mode == .stillWorking { confirmedAt = Date() }
        // "Stop" on the gap question: the gap is not counted and the timer stays off.
        if log.away != nil { mutate { $0.stop(now: Date()) } }
        set(.closed)
    }

    func showReport() {
        set(.closed)
        openReport()
    }

    func hide(_ id: UUID) { mutate { $0.hide(id, now: Date()) } }
    func rename(_ id: UUID, to name: String) { mutate { $0.rename(id, to: name) } }
    func nudge(_ id: UUID, by delta: Double, week: DateInterval) { mutate { $0.nudge(id, by: delta, week: week, now: Date()) } }

    private func mutate(_ change: (inout TimeLog) -> Void) {
        var copy = log
        change(&copy)
        guard copy != log else { return }
        log = copy
        do {
            try file.save(copy)
            saveFailed = false
        } catch {
            saveFailed = true
            NSLog("Tock: save failed: \(error)")
        }
    }

    /// Fixed state for rendering screenshots.
    func preview(log: TimeLog, now: Date, mode: IslandMode) {
        self.log = log
        self.now = now
        self.mode = mode
    }
}
