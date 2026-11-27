import AppKit
import SwiftUI
import ServiceManagement
import Combine
import Carbon.HIToolbox

@main
enum Main {
    static func main() {
        let app = NSApplication.shared
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--snapshot"), args.count > i + 1 {
            Snapshot.run(into: URL(fileURLWithPath: args[i + 1]))
            return
        }
        let delegate = AppDelegate()
        app.delegate = delegate
        UserDefaults.standard.register(defaults: [AppDelegate.dockKey: true])
        app.setActivationPolicy(UserDefaults.standard.bool(forKey: AppDelegate.dockKey) ? .regular : .accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    static let dockKey = "showInDock"

    private var model: AppModel!
    private var island: IslandController!
    private var statusItem: NSStatusItem!
    private var reportWindow: NSWindow?
    private var hotKey: HotKey?
    private var dockItem: NSMenuItem?
    private var runningWatcher: AnyCancellable?
    private let loginItem = NSMenuItem(title: "Запускать при входе в систему", action: #selector(toggleLogin), keyEquivalent: "")

    /// A click on the Dock icon, or opening the app again, shows the week.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showReport()
        return false
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        for item in [panelItem(), reportItem()] { menu.addItem(item) }
        return menu
    }

    private func panelItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Показать панель", action: #selector(togglePanel), keyEquivalent: "t")
        item.keyEquivalentModifierMask = [.control, .option]
        item.target = self
        return item
    }

    private func reportItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Отчёт за неделю", action: #selector(showReportAction), keyEquivalent: "")
        item.target = self
        return item
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Two copies would overwrite each other's hours.
        if let id = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id).count > 1 {
            NSApp.terminate(nil)
            return
        }
        // TOCK_DATA points tests at a throwaway file.
        let url: URL
        if let path = ProcessInfo.processInfo.environment["TOCK_DATA"] {
            url = URL(fileURLWithPath: path)
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            url = support.appendingPathComponent("Tock/data.json")
            // Hours recorded under an earlier name move over, newest name first; old files stay as backups.
            do {
                for name in ["Pyatnitsa", "Zasechka"] {
                    try LogFile.adopt(support.appendingPathComponent("\(name)/data.json"), as: url)
                }
            } catch {
                // Starting empty would hide the old hours, so stop here.
                NSAlert(error: error).runModal()
                NSApp.terminate(nil)
                return
            }
        }
        model = AppModel(file: LogFile(url: url))
        model.openReport = { [weak self] in self?.showReport() }
        buildMenus()
        island = IslandController(model: model)
        hotKey = HotKey(keyCode: kVK_ANSI_T, modifiers: controlKey | optionKey) { [weak self] in self?.island.toggle() }
        if hotKey == nil { NSLog("Tock: ⌃⌥T is taken by another app") }
        model.launch()
    }

    private func buildMenus() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        // With the island hidden, this icon is what shows that time is being counted.
        runningWatcher = model.$log
            .map { log in log.running.flatMap { log.task($0.taskID)?.name } }
            .removeDuplicates()
            .sink { [weak self] task in
                self?.statusItem.button?.image = NSImage(systemSymbolName: task == nil ? "stopwatch" : "stopwatch.fill",
                                                         accessibilityDescription: "Tock")
                self?.statusItem.button?.toolTip = task.map { "Идёт таймер: \($0)" } ?? "Таймер выключен"
            }
        let menu = NSMenu()
        menu.delegate = self
        let dock = NSMenuItem(title: "Показывать значок в Dock", action: #selector(toggleDock), keyEquivalent: "")
        let quit = NSMenuItem(title: "Выйти из Tock", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        dockItem = dock
        for item in [panelItem(), reportItem(), .separator(), loginItem, dock, .separator(), quit] {
            if item.action != quit.action { item.target = self }
            menu.addItem(item)
        }
        statusItem.menu = menu

        // Without an Edit menu, text fields in a menu bar app cannot copy or paste.
        let main = NSMenu()
        // The first menu is always the application menu.
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        for item in [panelItem(), reportItem(), .separator()] { appMenu.addItem(item) }
        appMenu.addItem(withTitle: "Скрыть Tock", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Выйти из Tock", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Правка")
        edit.addItem(withTitle: "Отменить", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Вырезать", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Скопировать", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Вставить", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Выбрать всё", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(withTitle: "Закрыть окно", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        editItem.submenu = edit
        main.addItem(editItem)
        NSApp.mainMenu = main
    }

    func menuWillOpen(_ menu: NSMenu) {
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
        dockItem?.state = UserDefaults.standard.bool(forKey: Self.dockKey) ? .on : .off
    }

    @objc private func togglePanel() { island.toggle() }
    @objc private func showReportAction() { showReport() }

    @objc private func toggleDock() {
        let show = !UserDefaults.standard.bool(forKey: Self.dockKey)
        UserDefaults.standard.set(show, forKey: Self.dockKey)
        NSApp.setActivationPolicy(show ? .regular : .accessory)
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert(error: error)
            alert.informativeText = "Переместите Tock в папку «Программы» и попробуйте ещё раз"
            alert.runModal()
        }
    }

    private func showReport() {
        if reportWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 480),
                                  styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            window.title = "Отчёт за неделю"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.appearance = NSAppearance(named: .darkAqua)
            window.backgroundColor = NSColor(white: 0.075, alpha: 1)
            window.isReleasedWhenClosed = false
            window.center()
            reportWindow = window
        }
        // A fresh view each time, so the window always opens on the current week.
        if reportWindow?.isVisible != true {
            reportWindow?.contentViewController = NSHostingController(rootView: ReportView(model: model))
            reportWindow?.center()
        }
        NSApp.activate(ignoringOtherApps: true)
        reportWindow?.makeKeyAndOrderFront(nil)
    }
}
