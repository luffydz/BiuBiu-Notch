import AppKit
import SwiftUI

/// 设置窗口内容。
struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var clipboard: ClipboardStore

    var body: some View {
        Form {
            Section("通用") {
                Toggle("开机自动运行", isOn: Binding(
                    get: { settings.launchAtLogin },
                    set: { settings.setLaunchAtLogin($0) }
                ))
                if let message = settings.launchAtLoginMessage {
                    Text(message)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                Picker("启动时默认页", selection: $settings.defaultPage) {
                    ForEach(AppSettings.DefaultPage.allCases) { page in
                        Text(page.title).tag(page)
                    }
                }

                // 读起来是「鼠标移开后自动收起：0.45 秒」，比单写「鼠标移开后」明确
                Picker("鼠标移开后自动收起", selection: $settings.collapseDelay) {
                    ForEach(AppSettings.CollapseDelay.allCases) { delay in
                        Text(delay.title).tag(delay)
                    }
                }
            }

            Section("剪贴板") {
                Picker("最多保留", selection: $settings.clipboardLimit) {
                    ForEach(AppSettings.clipboardLimitOptions, id: \.self) { limit in
                        Text("\(limit) 条").tag(limit)
                    }
                }

                Picker("自动清理", selection: $settings.clipboardRetention) {
                    ForEach(AppSettings.Retention.allCases) { retention in
                        Text(retention.title).tag(retention)
                    }
                }

                HStack {
                    Text("当前 \(clipboard.entries.count) 条")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("清空历史") { clipboard.clear() }
                        .disabled(clipboard.entries.isEmpty)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 400)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// 设置窗口：app 是 accessory（无 Dock 图标、无主窗口），所以自己建一个窗口来承载，
/// 点击菜单栏「设置…」时激活 app 再前置。
@MainActor
final class SettingsWindowController {
    private let settings: AppSettings
    private let clipboard: ClipboardStore
    private var window: NSWindow?

    init(settings: AppSettings, clipboard: ClipboardStore) {
        self.settings = settings
        self.clipboard = clipboard
    }

    func show() {
        if window == nil {
            let hosting = NSHostingView(rootView: SettingsView(settings: settings, clipboard: clipboard))
            // 宽度由内容定（400），高度给个下界，避免分组表单算出的理想高度过矮把内容裁掉
            let fitting = hosting.fittingSize
            let size = NSSize(width: 420, height: max(380, fitting.height))
            let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                             styleMask: [.titled, .closable],
                             backing: .buffered,
                             defer: false)
            w.title = "BiuBiu Notch 设置"
            w.contentView = hosting
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
