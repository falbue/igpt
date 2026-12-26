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
        case blue = "Синий", cyan = "Голубой", teal = "Бирюзовый", mint = "Мятный", green = "Зелёный"
        case indigo = "Индиго", purple = "Фиолетовый", lavender = "Лавандовый", pink = "Розовый", red = "Красный"
        case orange = "Оранжевый", yellow = "Жёлтый", brown = "Коричневый", graphite = "Графитовый", neutral = "Монохром"

        var color: UIColor {
            switch self {
            case .blue: return .systemBlue
            case .cyan: return .systemCyan
            case .teal: return .systemTeal
            case .mint: return .systemMint
            case .green: return .systemGreen
            case .indigo: return .systemIndigo
            case .purple: return .systemPurple
            case .lavender: return UIColor(red: 0.57, green: 0.42, blue: 0.86, alpha: 1)
            case .pink: return .systemPink
            case .red: return .systemRed
            case .orange: return .systemOrange
            case .yellow: return .systemYellow
            case .brown: return .systemBrown
            case .graphite: return .systemGray
            case .neutral: return .label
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

    static var compactContext: Bool {
        get { defaults.object(forKey: "chat.compactContext") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "chat.compactContext") }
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
