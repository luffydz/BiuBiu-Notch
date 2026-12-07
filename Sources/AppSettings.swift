import Combine
import Foundation
import ServiceManagement

/// 用户偏好：值存 UserDefaults，改完立刻生效（默认页这类只影响下次启动）。
@MainActor
final class AppSettings: ObservableObject {
    enum DefaultPage: Int, CaseIterable, Identifiable {
        case tasks = 0
        case music = 1
        case clipboard = 2

        var title: String {
            switch self {
            case .tasks: return "任务"
            case .music: return "音乐"
            case .clipboard: return "剪贴板"
            }
        }

        var id: Int { rawValue }
    }

    /// 0 表示「不自动收起」
    enum CollapseDelay: Double, CaseIterable, Identifiable {
        case fast = 0.2
        case normal = 0.45
        case relaxed = 0.8
        case never = 0

        var title: String {
            switch self {
            case .fast: return "0.2 秒"
            case .normal: return "0.45 秒"
            case .relaxed: return "0.8 秒"
            case .never: return "不自动收起"
            }
        }

        var id: Double { rawValue }
    }

    /// 0 表示永久保留
    enum Retention: Int, CaseIterable, Identifiable {
        case forever = 0
        case day = 1
        case week = 7

        var title: String {
            switch self {
            case .forever: return "永久保留"
            case .day: return "超过 1 天清理"
            case .week: return "超过 7 天清理"
            }
        }

        var id: Int { rawValue }
    }

    static let clipboardLimitOptions = [20, 40, 100]

    @Published var defaultPage: DefaultPage {
        didSet { defaults.set(defaultPage.rawValue, forKey: Key.defaultPage) }
    }

    @Published var collapseDelay: CollapseDelay {
        didSet { defaults.set(collapseDelay.rawValue, forKey: Key.collapseDelay) }
    }

    @Published var clipboardLimit: Int {
        didSet { defaults.set(clipboardLimit, forKey: Key.clipboardLimit) }
    }

    @Published var clipboardRetention: Retention {
        didSet { defaults.set(clipboardRetention.rawValue, forKey: Key.clipboardRetention) }
    }

    /// 开机自启的真实状态从系统读，不存自己的副本，免得界面和系统设置对不上
    @Published private(set) var launchAtLogin = false
    @Published private(set) var launchAtLoginMessage: String?

    private let defaults: UserDefaults

    private enum Key {
        static let defaultPage = "defaultPage"
        static let collapseDelay = "collapseDelay"
        static let clipboardLimit = "clipboardLimit"
        static let clipboardRetention = "clipboardRetention"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            Key.defaultPage: DefaultPage.music.rawValue,
            Key.collapseDelay: CollapseDelay.normal.rawValue,
            Key.clipboardLimit: 40,
            Key.clipboardRetention: Retention.forever.rawValue
        ])

        defaultPage = DefaultPage(rawValue: defaults.integer(forKey: Key.defaultPage)) ?? .music
        collapseDelay = CollapseDelay(rawValue: defaults.double(forKey: Key.collapseDelay)) ?? .normal
        clipboardLimit = defaults.integer(forKey: Key.clipboardLimit)
        clipboardRetention = Retention(rawValue: defaults.integer(forKey: Key.clipboardRetention)) ?? .forever

        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    /// app 必须在 /Applications 里才能注册成功；失败时界面会回读真实状态，不会假报成功
    func setLaunchAtLogin(_ enabled: Bool) {
        let service = SMAppService.mainApp
        do {
            if enabled {
                try service.register()
            } else {
                try service.unregister()
            }
            launchAtLoginMessage = nil
        } catch {
            NSLog("[settings] 开机自启设置失败：\(error.localizedDescription)")
            launchAtLoginMessage = "设置失败：\(error.localizedDescription)"
        }

        launchAtLogin = service.status == .enabled
        if service.status == .requiresApproval {
            launchAtLoginMessage = "需要在「系统设置 → 通用 → 登录项」里允许"
        }
    }
}
