import SwiftUI
import AppKit

@main
struct QuickTasksApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // 刘海挂件没有主窗口。真正的设置窗口由 AppDelegate 自己建（见 SettingsWindowController），
        // 这里的 Settings 场景只是 SwiftUI 要求的占位，万一被唤起点明了该去哪开。
        Settings {
            Text("设置请从菜单栏图标的「设置…」打开")
                .font(.system(size: 12))
                .padding(24)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let snapshotMode = ProcessInfo.processInfo.environment["QT_SNAPSHOT"] != nil
        || ProcessInfo.processInfo.environment["QT_FRAMES"] != nil
    private lazy var store = TaskStore(snapshot: snapshotMode)
    private lazy var settings = AppSettings()
    private lazy var clipboard = ClipboardStore(settings: settings)
    private lazy var controller = NotchController(store: store, settings: settings, clipboard: clipboard)
    private lazy var settingsWindow = SettingsWindowController(settings: settings, clipboard: clipboard)
    private var statusItem: NSStatusItem?
    private let hotKey = HotKeyCenter()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        controller.setup()
        setupStatusItem()
        setupEscapeMonitor()

        hotKey.onPress = { [weak self] in
            Task { @MainActor in self?.controller.toggle() }
        }
        hotKey.register()

        // 开发调试：QT_MUSIC_PROBE=1 时打印曲目与歌词状态
        MusicDebugProbe.startIfRequested()

        if snapshotMode { runSnapshot() }
    }

    // MARK: 菜单栏图标

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "checklist", accessibilityDescription: "BiuBiu Notch")
        item.button?.image?.isTemplate = true

        let menu = NSMenu()
        let toggle = NSMenuItem(title: "显示 / 收起面板", action: #selector(togglePanel), keyEquivalent: "t")
        toggle.target = self
        menu.addItem(toggle)

        let settingsItem = NSMenuItem(title: "设置…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())
        let quit = NSMenuItem(title: "退出 BiuBiu Notch", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        item.menu = menu
        statusItem = item
    }

    @objc private func togglePanel() {
        controller.toggle()
    }

    @objc private func openSettings() {
        settingsWindow.show()
    }

    @objc private func quit() {
        hotKey.unregister()
        NSApp.terminate(nil)
    }

    // MARK: Esc 收起

    private func setupEscapeMonitor() {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.keyCode == 53 else { return event }
            Task { @MainActor in self.controller.collapse() }
            return nil
        }
    }

    // MARK: 截图（开发用）

    private func captureWindow(to path: String) {
        guard let window = controller.panelForSnapshot,
              let view = window.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: URL(fileURLWithPath: path))
        }
    }

    private func runSnapshot() {
        if let prefix = ProcessInfo.processInfo.environment["QT_FRAMES"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                Task { @MainActor in
                    self.controller.expand()
                    for (index, delay) in [0.03, 0.10, 0.18, 0.30, 0.55].enumerated() {
                        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                            self.captureWindow(to: "\(prefix)-\(index).png")
                        }
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { NSApp.terminate(nil) }
                }
            }
            return
        }
        guard let path = ProcessInfo.processInfo.environment["QT_SNAPSHOT"] else { return }
        let collapsedOnly = ProcessInfo.processInfo.environment["QT_COLLAPSED"] == "1"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            Task { @MainActor in
                if !collapsedOnly { self.controller.expand() }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                    if let window = self.controller.panelForSnapshot,
                       let view = window.contentView,
                       let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                        view.cacheDisplay(in: view.bounds, to: rep)
                        if let data = rep.representation(using: .png, properties: [:]) {
                            try? data.write(to: URL(fileURLWithPath: path))
                        }
                    }
                    NSApp.terminate(nil)
                }
            }
        }
    }
}
