import SwiftUI
import AppKit

struct ReportView: View {
    @ObservedObject var model: AppModel
    @State var weekDate = Date()
    @State private var copied = false
    @State private var renaming: UUID?
    @State private var newName = ""
    @FocusState private var renameFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var week: DateInterval { Week.containing(weekDate) }
    private var isCurrentWeek: Bool { week == Week.containing(model.now) }

    var body: some View {
        let lines = model.log.report(week: week, now: model.now)
        let total = lines.reduce(0) { $0 + $1.hours }
        VStack(alignment: .leading, spacing: 20) {
            weekSwitcher
            HStack(alignment: .bottom, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(Format.number(total))
                        .font(.system(size: 44, weight: .medium).monospacedDigit())
                        .foregroundStyle(Theme.primary)
                        .contentTransition(.numericText())
                    Text("\(Format.hoursWord(total)) в отчёте").font(Theme.body).foregroundStyle(Theme.secondary)
                }
                Spacer()
                DayBars(model: model, week: week)
            }
            .padding(.horizontal, 8)

            if lines.isEmpty {
                VStack(spacing: 8) {
                    Dial(seconds: 0, isRunning: false, size: 28)
                    Text("За эту неделю записей нет").font(Theme.body).foregroundStyle(Theme.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(lines) { row($0) }
                    }
                }
            }

            HStack {
                Text("Округлено до получаса")
                    .font(Theme.caption).foregroundStyle(Theme.muted)
                Spacer()
                Button { copy(lines) } label: {
                    Label(copied ? "Скопировано" : "Скопировать", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .frame(width: 128)
                }
                .buttonStyle(PressStyle(kind: .primary))
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(lines.isEmpty)
            }
            .padding(.leading, 8)
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 20)
        .frame(width: 480, height: 480)
        .background(Theme.window)
        .preferredColorScheme(.dark)
        .animation(reduceMotion ? nil : Theme.morph, value: lines)
    }

    private var weekSwitcher: some View {
        HStack(spacing: 4) {
            Text(title).font(Theme.title).foregroundStyle(Theme.primary).padding(.leading, 8)
            Spacer()
            Button { shift(-1) } label: { Image(systemName: "chevron.left") }
                .buttonStyle(PressStyle(kind: .quiet)).help("Прошлая неделя").accessibilityLabel("Прошлая неделя")
            Button { shift(1) } label: { Image(systemName: "chevron.right") }
                .buttonStyle(PressStyle(kind: .quiet)).help("Следующая неделя").accessibilityLabel("Следующая неделя")
                .disabled(isCurrentWeek)
        }
    }

    private var title: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        let last = week.end.addingTimeInterval(-1)
        let sameMonth = Week.calendar.component(.month, from: week.start) == Week.calendar.component(.month, from: last)
        f.setLocalizedDateFormatFromTemplate("dMMMM")
        let end = f.string(from: last)
        if sameMonth { return "\(Week.calendar.component(.day, from: week.start))–\(end)" }
        return "\(f.string(from: week.start)) – \(end)"
    }

    private func shift(_ by: Int) {
        weekDate = Week.calendar.date(byAdding: .weekOfYear, value: by, to: weekDate) ?? weekDate
        copied = false
    }

    private func row(_ line: ReportLine) -> some View {
        HStack(spacing: 8) {
            if renaming == line.id {
                TextField("Название", text: $newName)
                    .textFieldStyle(.plain)
                    .font(Theme.body)
                    .focused($renameFocused)
                    .onSubmit { model.rename(line.id, to: newName); renaming = nil }
                    .onExitCommand { renaming = nil }
            } else {
                Text(line.name).font(Theme.body).foregroundStyle(Theme.primary).lineLimit(1)
                    .onTapGesture(count: 2) { beginRename(line) }
                    .contextMenu { Button("Переименовать") { beginRename(line) } }
                    .help("Дважды нажмите, чтобы переименовать")
            }
            Spacer(minLength: 8)
            Button { change(line.id, by: -TimeLog.reportStep) } label: { Image(systemName: "minus") }
                .buttonStyle(PressStyle(kind: .quiet)).accessibilityLabel("Убрать полчаса")
            Text(Format.hours(line.hours))
                .font(Theme.strong.monospacedDigit())
                .foregroundStyle(Theme.primary)
                .contentTransition(.numericText())
                .frame(width: 76)
            Button { change(line.id, by: TimeLog.reportStep) } label: { Image(systemName: "plus") }
                .buttonStyle(PressStyle(kind: .quiet)).accessibilityLabel("Добавить полчаса")
        }
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .frame(height: 40)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.surface))
    }

    private func beginRename(_ line: ReportLine) {
        newName = line.name
        renaming = line.id
        DispatchQueue.main.async { renameFocused = true }
    }

    private func change(_ id: UUID, by delta: Double) {
        copied = false
        model.nudge(id, by: delta, week: week)
    }

    private func copy(_ lines: [ReportLine]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(Format.reportText(lines), forType: .string)
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        withAnimation(Theme.quick) { copied = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { withAnimation(Theme.quick) { copied = false } }
    }
}

/// Time the timer recorded on each day of the week. Manual corrections have no day, so they are not here.
private struct DayBars: View {
    @ObservedObject var model: AppModel
    var week: DateInterval

    private static let names = ["Пн", "Вт", "Ср", "Чт", "Пт", "Сб", "Вс"]
    private static let height: CGFloat = 48

    var body: some View {
        let days: [DateInterval] = (0..<7).map { i in
            Week.today(Week.calendar.date(byAdding: .day, value: i, to: week.start)!)
        }
        let values = days.map { day in
            model.log.tasks.reduce(0) { $0 + model.log.seconds(for: $1.id, in: day, now: model.now) }
        }
        let scale = max(values.max() ?? 0, 4 * 3600)
        HStack(alignment: .bottom, spacing: 8) {
            ForEach(0..<7, id: \.self) { i in
                let isToday = days[i].contains(model.now)
                VStack(spacing: 8) {
                    ZStack(alignment: .bottom) {
                        Capsule().fill(Theme.surface)
                        if values[i] >= 60 {
                            Capsule()
                                .fill(isToday ? Theme.accent : Color.white.opacity(0.4))
                                .frame(height: max(8, Self.height * values[i] / scale))
                        }
                    }
                    .frame(width: 8, height: Self.height)
                    Text(Self.names[i]).font(Theme.caption).foregroundStyle(isToday ? Theme.primary : Theme.muted)
                }
                .frame(width: 20)
                .help("\(Self.names[i]): \(Format.duration(values[i])) по таймеру")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(Self.names[i]): \(Format.duration(values[i]))")
            }
        }
    }
}
