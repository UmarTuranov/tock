import Foundation

var failures = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if !ok { failures += 1; print("FAIL line \(line): \(what)") }
}

@main struct CoreTests {
    static func main() throws {
        var cal = Week.calendar
        cal.timeZone = TimeZone(identifier: "Asia/Dushanbe")!
        // Monday 2026-11-23 10:00
        let t0 = cal.date(from: DateComponents(year: 2026, month: 11, day: 23, hour: 10))!
        func at(_ min: Double) -> Date { t0.addingTimeInterval(min * 60) }
        let week = Week.containing(t0, calendar: cal)

        var log = TimeLog()
        check(log.addTask(named: "   ", now: t0) == nil, "blank name rejected")
        let mega = log.addTask(named: " Лендинг ", now: t0)!
        check(log.addTask(named: "лендинг", now: t0) == mega, "no duplicate by case")
        let chats = log.addTask(named: "Чаты", now: t0)!

        log.start(mega, now: t0)
        log.start(mega, now: at(10))
        check(log.segments.isEmpty && log.running?.start == t0, "restarting same task keeps start")
        log.start(chats, now: at(120))
        check(log.seconds(for: mega, in: week, now: at(120)) == 7200, "switch closes previous")
        check(log.recentTasks.first?.id == chats, "recent first")
        log.stop(now: at(150))

        // short absence resumes silently
        log.start(mega, now: at(200)); log.leave(at: at(210))
        check(log.comeBack(now: at(211)) == .resumed, "short gap resumes")
        check(log.running?.start == at(210), "resumed from leave moment")
        log.stop(now: at(220))
        check(log.seconds(for: mega, in: week, now: at(220)) == 7200 + 1200, "short gap counted")

        // long absence asks; break is dropped
        log.start(chats, now: at(300)); log.leave(at: at(330))
        log.leave(at: at(340))
        if case .ask(let a, let gap) = log.comeBack(now: at(360)) {
            check(a.since == at(330) && gap == 1800, "first leave wins")
        } else { check(false, "expected ask") }
        var asWork = log
        log.skipAway(now: at(360)); log.stop(now: at(390))
        check(log.seconds(for: chats, in: week, now: at(390)) == 90 * 60, "break not counted")
        asWork.countAway(now: at(360)); asWork.stop(now: at(390))
        check(asWork.seconds(for: chats, in: week, now: at(390)) == 120 * 60, "work gap counted")

        // very long absence is not offered
        log.start(mega, now: at(400)); log.leave(at: at(410))
        check(log.comeBack(now: at(410 + 600)) == .expired && log.away == nil && log.running == nil, "expired")
        check(log.comeBack(now: at(1100)) == .nothing, "nothing after expiry")

        // leaving before start never produces negative time
        log.start(mega, now: at(1200)); log.leave(at: at(1100))
        check(log.away?.since == at(1200), "leave clamped")
        log.stop(now: at(1210))

        // week boundary clips a segment
        var b = TimeLog()
        let id = b.addTask(named: "Ночь", now: t0)!
        b.start(id, now: week.end.addingTimeInterval(-3600)); b.stop(now: week.end.addingTimeInterval(7200))
        check(b.seconds(for: id, in: week, now: week.end) == 3600, "clipped end")
        check(b.seconds(for: id, in: Week.containing(week.end, calendar: cal), now: week.end) == 7200, "clipped start")

        // report rounding and nudging
        check(TimeLog.roundedHours(299) == 0, "noise dropped")
        check(TimeLog.roundedHours(600) == 0.5, "minimum half")
        check(TimeLog.roundedHours(3600 * 2.2) == 2.0, "round down")
        check(TimeLog.roundedHours(3600 * 2.3) == 2.5, "round up")
        var r = TimeLog()
        let m = r.addTask(named: "Лендинг", now: t0)!
        r.start(m, now: t0); r.stop(now: at(130))
        check(Format.reportText(r.report(week: week, now: at(130))) == "Лендинг – 2 часа", "report text")
        r.nudge(m, by: 0.5, week: week, now: at(130))
        check(r.report(week: week, now: at(130)).first?.hours == 2.5, "nudge up")
        for _ in 0..<10 { r.nudge(m, by: -0.5, week: week, now: at(130)) }
        check(r.report(week: week, now: at(130)).isEmpty, "nudge floor")
        r.nudge(m, by: 0.5, week: week, now: at(130))
        check(r.report(week: week, now: at(130)).first?.hours == 0.5, "nudge back from zero")

        check(Format.hours(1) == "1 час" && Format.hours(3.5) == "3,5 часа" && Format.hours(5) == "5 часов"
              && Format.hours(11) == "11 часов" && Format.hours(21) == "21 час", "russian plurals")
        check(Format.clock(5045) == "1:24:05" && Format.clock(65) == "01:05", "clock")
        check(Format.duration(7800) == "2 ч 10 мин" && Format.duration(1500) == "25 мин", "duration")

        // persistence
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let file = LogFile(url: dir.appendingPathComponent("data.json"))
        check(file.load() == TimeLog(), "missing file is empty")
        try file.save(r)
        check(file.load() == r, "round trip")
        try Data("garbage".utf8).write(to: file.url)
        check(file.load() == TimeLog(), "broken file is empty")
        let kept = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        check(kept.contains { $0.contains("broken") }, "broken file preserved")
        // moving hours over from the old name
        let old = dir.appendingPathComponent("old/data.json"), new = dir.appendingPathComponent("new/data.json")
        try LogFile.adopt(old, as: new)
        check(!FileManager.default.fileExists(atPath: new.path), "nothing to adopt")
        try LogFile(url: old).save(r)
        try LogFile.adopt(old, as: new)
        check(LogFile(url: new).load() == r && LogFile(url: old).load() == r, "hours copied, original kept")
        try LogFile(url: new).save(TimeLog())
        try LogFile.adopt(old, as: new)
        check(LogFile(url: new).load() == TimeLog(), "newer hours not overwritten")
        try? FileManager.default.removeItem(at: dir)

        print(failures == 0 ? "All core tests passed" : "\(failures) failures")
        exit(failures == 0 ? 0 : 1)
    }
}
