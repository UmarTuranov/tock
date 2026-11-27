import SwiftUI

/**----------------------------------------------------------------
 * Geometry
 *----------------------------------------------------------------*/
struct NotchMetrics: Equatable {
    /// Zero on screens without a camera housing.
    var notchWidth: CGFloat
    var height: CGFloat

    static let flat = NotchMetrics(notchWidth: 0, height: 32)
}

final class IslandGeometry: ObservableObject {
    @Published var metrics = NotchMetrics.flat
    /// The size the island is settling into, used for hover and click-through.
    var size = CGSize.zero
    /// The pointer is over the closed island: it swells a little before opening.
    @Published var isPeeking = false
}

/// Flat top that flows into the screen edge, round bottom.
struct IslandShape: Shape {
    var flare: CGFloat
    var radius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(flare, radius) }
        set { flare = newValue.first; radius = newValue.second }
    }

    func path(in r: CGRect) -> Path {
        var p = Path()
        let left = r.minX + flare, right = r.maxX - flare
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: left, y: r.minY + flare), control: CGPoint(x: left, y: r.minY))
        p.addLine(to: CGPoint(x: left, y: r.maxY - radius))
        p.addQuadCurve(to: CGPoint(x: left + radius, y: r.maxY), control: CGPoint(x: left, y: r.maxY))
        p.addLine(to: CGPoint(x: right - radius, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: right, y: r.maxY - radius), control: CGPoint(x: right, y: r.maxY))
        p.addLine(to: CGPoint(x: right, y: r.minY + flare))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: right, y: r.minY))
        p.closeSubpath()
        return p
    }
}

private struct SizeReader: NSViewRepresentable {
    var report: (CGSize) -> Void

    final class Probe: NSView {
        var report: (CGSize) -> Void = { _ in }
        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            report(newSize)
        }
    }

    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) {
        view.report = report
        if view.frame.size != .zero { report(view.frame.size) }
    }
}

/**----------------------------------------------------------------
 * Island
 *----------------------------------------------------------------*/
/// Which piece of content is on screen. Each one is laid out at its natural size.
private enum Layer: Hashable {
    case closed, tasks, away, stillWorking, reportReady

    init(_ mode: IslandMode) {
        switch mode {
        case .closed: self = .closed
        case .tasks: self = .tasks
        case .away: self = .away
        case .stillWorking: self = .stillWorking
        case .reportReady: self = .reportReady
        }
    }
}

struct IslandView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var geometry: IslandGeometry
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// A copy of `model.mode` that only changes inside an explicit animation.
    /// Implicit `.animation(value:)` never ran here: the island jumped between states in one frame.
    @State private var mode = IslandMode.closed
    /// The black shape. It springs towards the natural size of the current content.
    @State private var box = CGSize.zero

    private var isOpen: Bool { mode != .closed }
    private var peek: CGFloat { geometry.isPeeking && !isOpen ? 1 : 0 }
    private var flare: CGFloat { isOpen ? 12 : peek * 6 }
    /// On a screen without a notch even the thinnest strip would show, so it fades out completely.
    private var isInvisible: Bool { !isOpen && peek == 0 && geometry.metrics.notchWidth == 0 }
    private var radius: CGFloat { isOpen ? 24 : 12 }
    static let openWidth: CGFloat = 424

    var body: some View {
        VStack(spacing: 0) {
            island
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .preferredColorScheme(.dark)
        .onAppear { mode = model.mode }
        .onReceive(model.$mode.removeDuplicates()) { new in
            guard new != mode else { return }
            withAnimation(animation(opening: new != .closed)) { mode = new }
        }
    }

    private func animation(opening: Bool) -> Animation {
        reduceMotion ? Theme.quick : opening ? Theme.open : Theme.close
    }

    private var island: some View {
        let shape = IslandShape(flare: flare, radius: radius)
        let width = box.width + peek * 14
        let height = box.height + peek * 4
        return ZStack(alignment: .top) {
            layer
        }
        .frame(width: width, height: height, alignment: .top)
        .background(Theme.island)
        .clipShape(shape)
        .contentShape(shape)
        .shadow(color: .black.opacity(isOpen ? 0.38 : peek * 0.3), radius: isOpen ? 18 : 8, y: isOpen ? 8 : 4)
        .opacity(isInvisible ? 0 : 1)
        .animation(reduceMotion ? nil : Theme.peek, value: geometry.isPeeking)
    }

    @ViewBuilder private var layer: some View {
        if isOpen {
            VStack(spacing: 0) {
                header
                panel
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                    .padding(.bottom, 12)
            }
            .frame(width: Self.openWidth)
            .padding(.horizontal, 12)
            .fixedSize()
            .background(SizeReader { fit($0, for: Layer(mode)) })
            .id(Layer(mode))
            .transition(reduceMotion ? .opacity : .surface)
        } else {
            collapsed
                .fixedSize()
                .background(SizeReader { fit($0, for: .closed) })
                .id(Layer.closed)
                .transition(reduceMotion ? .opacity : .surface)
        }
    }

    /// Springs the shape to a newly measured size. Leaving layers still report, so they are ignored.
    private func fit(_ size: CGSize, for layer: Layer) {
        DispatchQueue.main.async {
            guard layer == Layer(mode), size != box, size.width > 0 else { return }
            geometry.size = size
            if box == .zero {
                box = size
            } else {
                let growing = size.height >= box.height
                withAnimation(animation(opening: growing)) { box = size }
            }
        }
    }

    /**------------------------------------------------------------
     * Collapsed: out of sight
     *------------------------------------------------------------*/
    /// Nothing is drawn over other content: with a notch the shape hides exactly behind the camera,
    /// without one it is invisible. This area is still where the pointer calls the island back.
    private var collapsed: some View {
        let m = geometry.metrics
        let hasNotch = m.notchWidth > 0
        return Color.clear
            .frame(width: hasNotch ? m.notchWidth : 160, height: hasNotch ? m.height : 1)
            .accessibilityElement()
            .accessibilityLabel(model.runningTask.map { "Идёт таймер: \($0.name)" } ?? "Таймер выключен")
    }

    /// The strip level with the camera: nothing may sit under the notch itself.
    private var header: some View {
        let side = (Self.openWidth - max(geometry.metrics.notchWidth, 24)) / 2
        return HStack(spacing: 0) {
            HStack(spacing: 8) {
                Dial(seconds: model.elapsed, isRunning: model.log.running != nil, size: 14)
                Text(model.log.running != nil ? "Идёт" : "Пауза")
                    .font(Theme.caption).foregroundStyle(Theme.muted)
            }
            .padding(.leading, 12)
            .frame(width: side, alignment: .leading)
            Spacer(minLength: 0)
            Text("Сегодня \(Format.duration(model.todayTotal))")
                .font(Theme.caption.monospacedDigit())
                .foregroundStyle(Theme.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .padding(.trailing, 8)
                .frame(width: side, alignment: .trailing)
        }
        .frame(height: geometry.metrics.height)
    }

    @ViewBuilder private var panel: some View {
        switch mode {
        case .closed:
            EmptyView()
        case .tasks(let asking):
            TaskPicker(model: model, asking: asking)
        case .away(let since, let gap, let id):
            Prompt(title: "Вас не было \(Format.duration(gap))",
                   detail: "«\(model.log.task(id)?.name ?? "")», с \(since.formatted(date: .omitted, time: .shortened))") {
                Button("Это работа", action: model.countAway).buttonStyle(PressStyle(kind: .primary))
                    .help("Созвон или обсуждение: время войдёт в задачу")
                Button("Перерыв", action: model.skipAway).buttonStyle(PressStyle())
                    .help("Не считать это время и продолжить")
                Spacer()
                Button("Другая задача", action: model.chooseAnother).buttonStyle(PressStyle(kind: .quiet))
                Button("Стоп", action: model.notNow).buttonStyle(PressStyle(kind: .quiet))
            }
        case .stillWorking:
            Prompt(title: "Всё ещё «\(model.runningTask?.name ?? "")»?",
                   detail: "Таймер идёт \(Format.duration(model.elapsed))") {
                Button("Да, продолжаю", action: model.confirmStillWorking).buttonStyle(PressStyle(kind: .primary))
                Button("Другая задача") { model.set(.tasks(asking: true)) }.buttonStyle(PressStyle())
                Spacer()
                Button("Стоп", action: model.stop).buttonStyle(PressStyle(kind: .quiet))
            }
        case .reportReady:
            Prompt(title: "Отчёт за неделю готов",
                   detail: "Проверьте часы перед отправкой") {
                Button("Открыть отчёт", action: model.showReport).buttonStyle(PressStyle(kind: .primary))
                Spacer()
                Button("Позже", action: model.notNow).buttonStyle(PressStyle(kind: .quiet))
            }
        }
    }
}

private struct Prompt<Actions: View>: View {
    var title: String
    var detail: String
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(Theme.title).foregroundStyle(Theme.primary).lineLimit(1)
                Text(detail).font(Theme.body).foregroundStyle(Theme.secondary).lineLimit(1)
            }
            .padding(.horizontal, 8)
            HStack(spacing: 8) { actions }
        }
    }
}

/**----------------------------------------------------------------
 * Task picker
 *----------------------------------------------------------------*/
private struct TaskPicker: View {
    @ObservedObject var model: AppModel
    var asking: Bool
    @FocusState private var focused: Bool

    private static let rowHeight: CGFloat = 36
    private static let visibleRows = 5

    var body: some View {
        let tasks = model.filteredTasks
        VStack(alignment: .leading, spacing: 8) {
            if asking || model.log.running == nil {
                Text("Над чем работаете?")
                    .font(Theme.title).foregroundStyle(Theme.primary)
                    .padding(.horizontal, 8)
            }
            field
            if !tasks.isEmpty {
                ScrollView(showsIndicators: tasks.count > Self.visibleRows) {
                    VStack(spacing: 2) {
                        ForEach(Array(tasks.enumerated()), id: \.element.id) { index, task in
                            TaskRow(model: model, task: task).modifier(Arrive(index: index))
                        }
                    }
                }
                .frame(height: CGFloat(min(tasks.count, Self.visibleRows)) * (Self.rowHeight + 2) - 2)
            } else if model.log.recentTasks.isEmpty && model.draft.isEmpty {
                Text("Напишите первую задачу и нажмите Return")
                    .font(Theme.body).foregroundStyle(Theme.muted)
                    .padding(.horizontal, 8).frame(height: Self.rowHeight)
            }
            if model.saveFailed {
                Label("Не удалось сохранить. Проверьте место на диске", systemImage: "exclamationmark.triangle")
                    .font(Theme.caption).foregroundStyle(Theme.accent).padding(.horizontal, 8)
            }
            footer
        }
        .animation(Theme.morph, value: tasks.map(\.id))
    }

    private var field: some View {
        HStack(spacing: 8) {
            Image(systemName: "plus").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.muted).frame(width: 16)
            TextField("Найти или добавить задачу", text: $model.draft)
                .textFieldStyle(.plain)
                .font(Theme.body)
                .foregroundStyle(Theme.primary)
                .focused($focused)
                .onSubmit(model.submitDraft)
            if !model.draft.isEmpty { Keycap(text: "return") }
        }
        .padding(.horizontal, 12)
        .frame(height: Self.rowHeight)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(focused ? Theme.accent.opacity(0.6) : Theme.hairline))
        .animation(Theme.quick, value: focused)
        .onChange(of: model.focusRequest) { _ in focused = true }
    }

    private var footer: some View {
        HStack(spacing: 4) {
            Button(action: model.showReport) { Label("Отчёт", systemImage: "list.bullet.rectangle") }
                .buttonStyle(PressStyle(kind: .quiet))
            Spacer()
            if model.log.running != nil {
                Button(action: model.stop) { Label("Остановить", systemImage: "stop.fill") }
                    .buttonStyle(PressStyle(kind: .quiet))
            } else if asking {
                Button("Не сейчас", action: model.notNow).buttonStyle(PressStyle(kind: .quiet))
                    .help("Не спрашивать час")
            } else {
                Keycap(text: "⌃⌥T")
            }
        }
    }
}

/// Rows follow each other in, a few milliseconds apart.
private struct Arrive: ViewModifier {
    var index: Int
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(shown || reduceMotion ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : -8)
            .onAppear {
                withAnimation(Theme.morph.delay(0.09 + 0.035 * Double(min(index, 5)))) { shown = true }
            }
    }
}

private struct TaskRow: View {
    @ObservedObject var model: AppModel
    var task: WorkTask
    @State private var hover = false

    var body: some View {
        let isRunning = model.log.running?.taskID == task.id
        let today = model.todaySeconds(task.id)
        Button {
            isRunning ? model.stop() : model.start(task.id)
        } label: {
            HStack(spacing: 8) {
                Group {
                    if isRunning && !hover {
                        Dial(seconds: model.elapsed, isRunning: true, size: 14)
                    } else {
                        Image(systemName: isRunning ? "pause.fill" : "play.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(hover ? Theme.primary : Theme.muted)
                    }
                }
                .frame(width: 16)
                Text(task.name).font(isRunning ? Theme.strong : Theme.body).foregroundStyle(Theme.primary).lineLimit(1)
                Spacer(minLength: 8)
                if isRunning {
                    Text(Format.clock(model.elapsed)).font(Theme.strong.monospacedDigit()).foregroundStyle(Theme.accent)
                } else if today >= 60 {
                    Text(Format.duration(today)).font(Theme.caption.monospacedDigit()).foregroundStyle(Theme.muted)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(hover ? Theme.surfaceHover : isRunning ? Theme.surface : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPress())
        .onHover { hover = $0 }
        .animation(Theme.quick, value: hover)
        .contextMenu { Button("Убрать из списка") { model.hide(task.id) } }
        .accessibilityLabel(isRunning ? "Остановить \(task.name)" : "Начать \(task.name)")
    }
}

private struct RowPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(Theme.quick, value: configuration.isPressed)
    }
}
