import UIKit

enum ChatPreferences {
    enum Theme: String, CaseIterable {
        case system = "Как в системе", light = "Светлая", dark = "Тёмная", oled = "OLED"

        var style: UIUserInterfaceStyle {
            switch self {
            case .system: return .unspecified
            case .light: return .light
            case .dark, .oled: return .dark
            }
        }
    }

    enum Accent: String, CaseIterable {
        case blue = "Синий", teal = "Бирюзовый", purple = "Фиолетовый", orange = "Оранжевый"

        var color: UIColor {
            switch self {
            case .blue: return .systemBlue
            case .teal: return .systemTeal
            case .purple: return .systemPurple
            case .orange: return .systemOrange
            }
        }
    }

    enum TextSize: String, CaseIterable {
        case normal = "Стандартный", large = "Крупный"
    }

    private static let defaults = UserDefaults.standard

    static var theme: Theme {
        get { defaults.string(forKey: "chat.theme").flatMap(Theme.init(rawValue:)) ?? (defaults.bool(forKey: "oled") ? .oled : .system) }
        set { defaults.set(newValue.rawValue, forKey: "chat.theme") }
    }

    static var accent: Accent {
        get { defaults.string(forKey: "chat.accent").flatMap(Accent.init(rawValue:)) ?? .blue }
        set { defaults.set(newValue.rawValue, forKey: "chat.accent") }
    }

    static var textSize: TextSize {
        get { defaults.string(forKey: "chat.textSize").flatMap(TextSize.init(rawValue:)) ?? .normal }
        set { defaults.set(newValue.rawValue, forKey: "chat.textSize") }
    }

    static var followsResponse: Bool {
        get { defaults.object(forKey: "chat.follow") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "chat.follow") }
    }

    static func preferredModel(for account: String) -> String? {
        defaults.string(forKey: "chat.model." + account)
    }

    static func setPreferredModel(_ slug: String?, for account: String) {
        defaults.set(slug, forKey: "chat.model." + account)
    }

    static func bodyFont() -> UIFont {
        .preferredFont(forTextStyle: textSize == .large ? .title3 : .body)
    }

    @MainActor static func apply(to window: UIWindow?) {
        window?.overrideUserInterfaceStyle = theme.style
        window?.tintColor = accent.color
        window?.rootViewController?.view.backgroundColor = appBackground
    }
}
