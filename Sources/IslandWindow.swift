import AppKit
import SwiftUI
import Combine

final class IslandPanel: NSPanel {
    var onCancel: () -> Void = {}
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel() }
    // Without this AppKit pushes the window below the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Owns the window. It never resizes: only the shape inside animates, which keeps motion smooth.
/// Clicks pass through everywhere except the visible island.
final class IslandController {
    private let model: AppModel
    private let geometry = IslandGeometry()
    private let panel: IslandPanel
    private var monitors: [Any] = []
    private var watcher: AnyCancellable?
    private var pendingHover: DispatchWorkItem?
    private var isInside = false
    private var screenTimer: Timer?

    private static let canvas = CGSize(width: 480, height: 480)
    /// Long enough that a pointer on its way to the menu bar or a tab does not open the island.
    private static let openDelay = 0.35
    private static let closeDelay = 0.45

    init(model: AppModel) {
        self.model = model
        panel = IslandPanel(contentRect: NSRect(origin: .zero, size: Self.canvas),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.ignoresMouseEvents = true
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.contentView = FirstClickHostingView(rootView: IslandView(model: model, geometry: geometry))
        panel.onCancel = { [weak self] in self?.dismiss() }

        place(on: Self.screenUnderMouse())
        panel.orderFrontRegardless()
        observeMouse()

        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.place(on: Self.screenUnderMouse())
        }
        watcher = model.$mode.removeDuplicates().sink { [weak self] mode in
            guard let self else { return }
            self.geometry.isPeeking = false
            self.panel.orderFrontRegardless()
            if mode == .closed { self.releaseKeyboardAfterClosing() }
        }
    }

    /// Gives the keyboard back to whatever the user was typing in.
    /// Hiding the window right away would cut off the closing animation.
    private func releaseKeyboardAfterClosing() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            guard let self, self.model.mode == .closed, self.panel.isKeyWindow else { return }
            self.panel.orderOut(nil)
            self.panel.orderFrontRegardless()
        }
    }

    /// Opened from the menu bar or the keyboard shortcut.
    func toggle() {
        if model.mode == .closed {
            place(on: Self.screenUnderMouse())
            model.set(.tasks(asking: false))
            panel.makeKeyAndOrderFront(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in self?.model.focusRequest += 1 }
        } else {
            dismiss()
        }
    }

    private func dismiss() {
        // The gap question decides what goes into the report, so only its buttons may close it.
        if case .away = model.mode { return }
        if model.mode.isPrompt { model.notNow() } else { model.set(.closed) }
    }

    private static func screenUnderMouse() -> NSScreen {
        let point = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.screens[0]
    }

    static func metrics(for screen: NSScreen) -> NotchMetrics {
        if screen.safeAreaInsets.top > 0, let l = screen.auxiliaryTopLeftArea, let r = screen.auxiliaryTopRightArea {
            return NotchMetrics(notchWidth: screen.frame.width - l.width - r.width, height: screen.safeAreaInsets.top)
        }
        return .flat
    }

    private func place(on screen: NSScreen) {
        let m = Self.metrics(for: screen)
        if geometry.metrics != m { geometry.metrics = m }
        let origin = NSPoint(x: (screen.frame.midX - Self.canvas.width / 2).rounded(),
                             y: screen.frame.maxY - Self.canvas.height)
        if panel.frame.origin != origin { panel.setFrameOrigin(origin) }
    }

    private var islandRect: NSRect {
        let s = geometry.size
        // Two extra points above: the pointer rests exactly on maxY at the screen edge.
        return NSRect(x: panel.frame.midX - s.width / 2, y: panel.frame.maxY - s.height, width: s.width, height: s.height + 2)
    }

    private func observeMouse() {
        let moved: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        monitors.append(NSEvent.addGlobalMonitorForEvents(matching: moved) { [weak self] _ in self?.mouseMoved() } as Any)
        monitors.append(NSEvent.addLocalMonitorForEvents(matching: moved) { [weak self] e in self?.mouseMoved(); return e } as Any)
        monitors.append(NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, self.model.mode == .tasks(asking: false), !self.islandRect.contains(NSEvent.mouseLocation) else { return }
            self.model.set(.closed)
        } as Any)
        // The island also shrinks and grows under a still pointer.
        let t = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in self?.updateClickThrough() }
        RunLoop.main.add(t, forMode: .common)
        screenTimer = t
    }

    @discardableResult
    private func updateClickThrough() -> Bool {
        let inside = islandRect.contains(NSEvent.mouseLocation)
        if panel.ignoresMouseEvents == inside { panel.ignoresMouseEvents = !inside }
        return inside
    }

    private func mouseMoved() {
        if model.mode == .closed {
            // Follow the user to whichever display they are working on.
            place(on: Self.screenUnderMouse())
        }
        let inside = updateClickThrough()
        guard inside != isInside else { return }
        isInside = inside
        pendingHover?.cancel()
        geometry.isPeeking = inside && model.mode == .closed
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if inside, self.model.mode == .closed {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                self.model.set(.tasks(asking: false))
            } else if !inside, self.model.mode == .tasks(asking: false), self.model.draft.isEmpty {
                self.model.set(.closed)
            }
        }
        pendingHover = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (inside ? Self.openDelay : Self.closeDelay), execute: work)
    }
}
