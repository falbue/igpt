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

    static var heatProtection: Bool {
        get { defaults.object(forKey: "chat.heatProtection") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "chat.heatProtection") }
    }

    static var hot: Bool {
        guard heatProtection else { return false }
        let state = ProcessInfo.processInfo.thermalState
        return state == .serious || state == .critical
    }

    static var cacheSVG: Bool {
        get { defaults.object(forKey: "chat.cacheSVG") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "chat.cacheSVG") }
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

    enum Typeface: String, CaseIterable {
        case system = "Системный", rounded = "Округлый", serif = "С засечками", mono = "Моноширинный"

        var design: UIFontDescriptor.SystemDesign {
            switch self {
            case .system: return .default
            case .rounded: return .rounded
            case .serif: return .serif
            case .mono: return .monospaced
            }
        }
    }

    enum Width: String, CaseIterable {
        case compact = "Узкие", normal = "Стандартные", wide = "Широкие"
        var fraction: CGFloat {
            switch self {
            case .compact: return 0.66
            case .normal: return 0.82
            case .wide: return 0.95
            }
        }
    }

    enum Shape: String, CaseIterable {
        case square = "Прямые", normal = "Мягкие", round = "Округлые"
        var radius: CGFloat {
            switch self {
            case .square: return 4
            case .normal: return 16
            case .round: return 26
            }
        }
    }

    static var typeface: Typeface {
        get { defaults.string(forKey: "chat.font").flatMap(Typeface.init(rawValue:)) ?? .system }
        set { defaults.set(newValue.rawValue, forKey: "chat.font") }
    }

    static var width: Width {
        get { defaults.string(forKey: "chat.width").flatMap(Width.init(rawValue:)) ?? .normal }
        set { defaults.set(newValue.rawValue, forKey: "chat.width") }
    }

    static var shape: Shape {
        get { defaults.string(forKey: "chat.shape").flatMap(Shape.init(rawValue:)) ?? .normal }
        set { defaults.set(newValue.rawValue, forKey: "chat.shape") }
    }

    static var haptics: Bool {
        get { defaults.object(forKey: "chat.haptics") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "chat.haptics") }
    }

    @MainActor static func feedback() {
        if haptics { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    }

    static func bodyFont(style: UIFont.TextStyle? = nil) -> UIFont {
        let font = UIFont.preferredFont(forTextStyle: style ?? (textSize == .large ? .title3 : .body))
        guard let descriptor = font.fontDescriptor.withDesign(typeface.design) else { return font }
        return UIFont(descriptor: descriptor, size: 0)
    }

    @MainActor static func apply(to window: UIWindow?) {
        window?.overrideUserInterfaceStyle = theme.style
        window?.tintColor = accent.color
        window?.rootViewController?.view.backgroundColor = appBackground
    }
}
