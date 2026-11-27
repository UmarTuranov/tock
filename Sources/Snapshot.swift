import AppKit
import SwiftUI

/// Renders every island state and the report to PNG files with demo data, for design review.
enum Snapshot {
    static func run(into dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // Thursday 2026-11-26 15:00 local time.
        let now = Week.calendar.date(from: DateComponents(year: 2026, month: 11, day: 26, hour: 15))!
        var log = TimeLog()
        let names = ["Лендинг", "Чаты", "Фикс оплаты", "Ревью кода"]
        let ids = names.map { log.addTask(named: $0, now: now)! }
        func work(_ i: Int, daysAgo: Int, hour: Int, minutes: Int) {
            let start = Week.calendar.date(byAdding: .day, value: -daysAgo, to: now)!
                .addingTimeInterval(Double(hour - 15) * 3600)
            log.start(ids[i], now: start)
            log.stop(now: start.addingTimeInterval(Double(minutes) * 60))
        }
        work(0, daysAgo: 3, hour: 10, minutes: 190)
        work(2, daysAgo: 3, hour: 14, minutes: 95)
        work(1, daysAgo: 2, hour: 9, minutes: 205)
        work(0, daysAgo: 1, hour: 11, minutes: 160)
        work(3, daysAgo: 1, hour: 15, minutes: 65)
        work(1, daysAgo: 0, hour: 9, minutes: 55)
        work(2, daysAgo: 0, hour: 11, minutes: 35)
        var running = log
        running.start(ids[0], now: now.addingTimeInterval(-5047))

        let model = AppModel(file: LogFile(url: dir.appendingPathComponent("unused.json")))
        let notch = NotchMetrics(notchWidth: 185, height: 32)
        let states: [(String, TimeLog, IslandMode, NotchMetrics)] = [
            ("1-collapsed", running, .closed, notch),
            ("2-collapsed-idle", log, .closed, notch),
            ("3-ask", log, .tasks(asking: true), notch),
            ("4-running", running, .tasks(asking: false), notch),
            ("5-away", log, .away(since: now.addingTimeInterval(-1500), gap: 1500, taskID: ids[0]), notch),
            ("6-still", running, .stillWorking, notch),
            ("7-report-ready", log, .reportReady, notch),
            ("8-empty-external", TimeLog(), .tasks(asking: true), .flat),
            ("9-collapsed-external", running, .closed, .flat),
        ]
        for (name, state, mode, metrics) in states {
            model.preview(log: state, now: now, mode: mode)
            let geometry = IslandGeometry()
            geometry.metrics = metrics
            let view = IslandView(model: model, geometry: geometry)
                .background(Color(red: 0.36, green: 0.40, blue: 0.46))
            render(view, size: CGSize(width: 480, height: mode == .closed ? 64 : 420), to: dir.appendingPathComponent("\(name).png"))
        }
        model.preview(log: running, now: now, mode: .closed)
        render(ReportView(model: model, weekDate: now), size: CGSize(width: 480, height: 480), to: dir.appendingPathComponent("10-report.png"))
    }

    private static func render<V: View>(_ view: V, size: CGSize, to url: URL) {
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -4000, y: -4000), size: size),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        window.contentView = host
        window.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        window.orderOut(nil)
    }
}
