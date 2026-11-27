import Foundation

/**----------------------------------------------------------------
 * Models
 *----------------------------------------------------------------*/
struct WorkTask: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var lastUsed: Date
    var isHidden = false
}

/// A finished stretch of work on one task.
struct Segment: Codable, Equatable {
    var taskID: UUID
    var start: Date
    var end: Date
}

/// A manual correction made in the weekly report.
struct Adjustment: Codable, Equatable {
    var taskID: UUID
    var weekStart: Date
    var seconds: TimeInterval
}

struct Running: Codable, Equatable {
    var taskID: UUID
    var start: Date
}

/// The user left while the timer was running and has not said yet what the gap was.
struct Away: Codable, Equatable {
    var taskID: UUID
    var since: Date
}

enum ReturnOutcome: Equatable {
    case nothing
    /// Short absence, counted as work without asking.
    case resumed
    case ask(Away, TimeInterval)
    /// Too long ago to be a break inside one piece of work.
    case expired
}

struct ReportLine: Identifiable, Equatable {
    var id: UUID
    var name: String
    /// Rounded to half an hour.
    var hours: Double
}

/**----------------------------------------------------------------
 * State
 *----------------------------------------------------------------*/
struct TimeLog: Codable, Equatable {
    var tasks: [WorkTask] = []
    var segments: [Segment] = []
    var adjustments: [Adjustment] = []
    var running: Running?
    var away: Away?
    /// Last moment the app was known to be alive while the timer ran.
    var lastSeen: Date?

    static let silentResumeLimit: TimeInterval = 2 * 60
    static let askLimit: TimeInterval = 3 * 60 * 60
    static let reportStep: Double = 0.5

    var recentTasks: [WorkTask] {
        tasks.filter { !$0.isHidden }.sorted { $0.lastUsed > $1.lastUsed }
    }

    func task(_ id: UUID) -> WorkTask? { tasks.first { $0.id == id } }

    /// Returns the existing task with the same name, or creates one.
    mutating func addTask(named raw: String, now: Date) -> UUID? {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        if let i = tasks.firstIndex(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            tasks[i].isHidden = false
            return tasks[i].id
        }
        let task = WorkTask(name: name, lastUsed: now)
        tasks.append(task)
        return task.id
    }

    mutating func rename(_ id: UUID, to raw: String) {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let i = tasks.firstIndex(where: { $0.id == id }) else { return }
        tasks[i].name = name
    }

    mutating func hide(_ id: UUID, now: Date) {
        if running?.taskID == id { stop(now: now) }
        if away?.taskID == id { away = nil }
        if let i = tasks.firstIndex(where: { $0.id == id }) { tasks[i].isHidden = true }
    }

    mutating func start(_ id: UUID, now: Date) {
        away = nil
        if let i = tasks.firstIndex(where: { $0.id == id }) { tasks[i].lastUsed = now }
        if running?.taskID == id { return }
        closeRunning(at: now)
        running = Running(taskID: id, start: now)
        lastSeen = now
    }

    mutating func stop(now: Date) {
        closeRunning(at: now)
        away = nil
    }

    private mutating func closeRunning(at end: Date) {
        guard let r = running else { return }
        if end > r.start { segments.append(Segment(taskID: r.taskID, start: r.start, end: end)) }
        running = nil
        lastSeen = nil
    }

    /// Screen locked, Mac asleep or no input. `date` is when the user actually left.
    mutating func leave(at date: Date) {
        guard let r = running else { return }
        let left = max(date, r.start)
        closeRunning(at: left)
        away = Away(taskID: r.taskID, since: left)
    }

    mutating func comeBack(now: Date) -> ReturnOutcome {
        guard let a = away else { return .nothing }
        let gap = now.timeIntervalSince(a.since)
        if gap < Self.silentResumeLimit {
            countAway(now: now)
            return .resumed
        }
        if gap > Self.askLimit {
            away = nil
            return .expired
        }
        return .ask(a, gap)
    }

    /// The gap was work: the timer continues as if nobody left.
    mutating func countAway(now: Date) {
        guard let a = away else { return }
        away = nil
        running = Running(taskID: a.taskID, start: a.since)
        lastSeen = now
    }

    /// The gap was a break: drop it and continue from now.
    mutating func skipAway(now: Date) {
        guard let a = away else { return }
        start(a.taskID, now: now)
    }

    /**------------------------------------------------------------
     * Totals
     *------------------------------------------------------------*/
    func seconds(for id: UUID, in range: DateInterval, now: Date) -> TimeInterval {
        var all = segments.filter { $0.taskID == id }
        if let r = running, r.taskID == id, now > r.start {
            all.append(Segment(taskID: id, start: r.start, end: now))
        }
        return all.reduce(0) { sum, s in
            sum + max(0, min(s.end, range.end).timeIntervalSince(max(s.start, range.start)))
        }
    }

    private func adjustment(for id: UUID, weekStart: Date) -> TimeInterval {
        adjustments.filter { $0.taskID == id && $0.weekStart == weekStart }.reduce(0) { $0 + $1.seconds }
    }

    static func roundedHours(_ seconds: TimeInterval) -> Double {
        // Less than five minutes is noise; anything above shows as at least half an hour.
        guard seconds >= 5 * 60 else { return 0 }
        return max(reportStep, (seconds / 3600 / reportStep).rounded() * reportStep)
    }

    func report(week: DateInterval, now: Date) -> [ReportLine] {
        tasks.compactMap { task -> ReportLine? in
            let total = seconds(for: task.id, in: week, now: now) + adjustment(for: task.id, weekStart: week.start)
            let hours = Self.roundedHours(total)
            return hours > 0 ? ReportLine(id: task.id, name: task.name, hours: hours) : nil
        }
        .sorted { $0.hours != $1.hours ? $0.hours > $1.hours : $0.name < $1.name }
    }

    /// Moves a report line by `delta` hours, so the shown value changes by exactly that much.
    mutating func nudge(_ id: UUID, by delta: Double, week: DateInterval, now: Date) {
        let tracked = seconds(for: id, in: week, now: now)
        let current = Self.roundedHours(tracked + adjustment(for: id, weekStart: week.start))
        let target = max(0, current + delta)
        adjustments.removeAll { $0.taskID == id && $0.weekStart == week.start }
        adjustments.append(Adjustment(taskID: id, weekStart: week.start, seconds: target * 3600 - tracked))
    }
}

/**----------------------------------------------------------------
 * Formatting
 *----------------------------------------------------------------*/
enum Format {
    static func hoursWord(_ hours: Double) -> String {
        guard hours == hours.rounded() else { return "часа" }
        let n = Int(hours)
        if (11...14).contains(n % 100) { return "часов" }
        switch n % 10 {
        case 1: return "час"
        case 2, 3, 4: return "часа"
        default: return "часов"
        }
    }

    static func number(_ hours: Double) -> String {
        hours == hours.rounded() ? String(Int(hours)) : String(format: "%.1f", hours).replacingOccurrences(of: ".", with: ",")
    }

    static func hours(_ h: Double) -> String { "\(number(h)) \(hoursWord(h))" }

    /// "1:24:05" or "24:05" for the live timer.
    static func clock(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        return s >= 3600
            ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
            : String(format: "%02d:%02d", s / 60, s % 60)
    }

    /// "2 ч 10 мин" for totals and gaps.
    static func duration(_ seconds: TimeInterval) -> String {
        let m = max(0, Int(seconds) / 60)
        if m < 60 { return "\(m) мин" }
        return m % 60 == 0 ? "\(m / 60) ч" : "\(m / 60) ч \(m % 60) мин"
    }

    static func reportText(_ lines: [ReportLine]) -> String {
        lines.map { "\($0.name) – \(hours($0.hours))" }.joined(separator: "\n")
    }
}

enum Week {
    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.firstWeekday = 2
        c.locale = Locale(identifier: "ru_RU")
        return c
    }

    static func containing(_ date: Date, calendar: Calendar = Week.calendar) -> DateInterval {
        calendar.dateInterval(of: .weekOfYear, for: date)!
    }

    static func today(_ date: Date, calendar: Calendar = Week.calendar) -> DateInterval {
        calendar.dateInterval(of: .day, for: date)!
    }
}

/**----------------------------------------------------------------
 * Persistence
 *----------------------------------------------------------------*/
struct LogFile {
    let url: URL

    /// Copies a file from an older location, once. Never overwrites newer hours.
    static func adopt(_ old: URL, as new: URL) throws {
        let files = FileManager.default
        guard !files.fileExists(atPath: new.path), files.fileExists(atPath: old.path) else { return }
        try files.createDirectory(at: new.deletingLastPathComponent(), withIntermediateDirectories: true)
        try files.copyItem(at: old, to: new)
    }

    func load() -> TimeLog {
        guard let data = try? Data(contentsOf: url) else { return TimeLog() }
        if let log = try? JSONDecoder().decode(TimeLog.self, from: data) { return log }
        // Keep the unreadable file so the next save cannot destroy someone's hours.
        let backup = url.deletingPathExtension().appendingPathExtension("broken-\(Int(Date().timeIntervalSince1970)).json")
        try? FileManager.default.moveItem(at: url, to: backup)
        return TimeLog()
    }

    func save(_ log: TimeLog) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(log).write(to: url, options: .atomic)
    }
}
