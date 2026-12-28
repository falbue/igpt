import Foundation

struct ChatInstructions: Codable, Equatable {
    enum Role: String, Codable, CaseIterable {
        case standard, programmer, translator, teacher

        var title: String {
            switch self {
            case .standard: return "Без роли".igpt
            case .programmer: return "Программист".igpt
            case .translator: return "Переводчик".igpt
            case .teacher: return "Преподаватель".igpt
            }
        }

        var prompt: String {
            switch self {
            case .standard: return ""
            case .programmer: return "Отвечай как программист. Предлагай рабочий код, объясняй важные решения и показывай, как проверить результат.".igpt
            case .translator: return "Переводи текст на запрошенный язык, сохраняя смысл, тон и форматирование. Если язык неясен, уточни его. По умолчанию возвращай только перевод.".igpt
            case .teacher: return "Объясняй как преподаватель. Учитывай уровень собеседника, разбирай сложные идеи по шагам и приводи примеры.".igpt
            }
        }
    }

    struct Template: Codable, Equatable, Identifiable {
        var id = UUID()
        var name: String
        var body: String
        var symbol: String

        static func list(_ account: String, roles: Bool) -> [Self] {
            let key = (roles ? "roles." : "prompts.") + account
            guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
            return (try? JSONDecoder().decode([Self].self, from: data)) ?? []
        }

        static func save(_ items: [Self], account: String, roles: Bool) {
            UserDefaults.standard.set(try? JSONEncoder().encode(items), forKey: (roles ? "roles." : "prompts.") + account)
        }
    }

    var custom: Template?
    var role: Role?
    var text = ""
    var includeGeneral = true

    static func general(for account: String) -> Self {
        guard let data = UserDefaults.standard.data(forKey: "chat.instructions." + account),
              let stored = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return stored
    }

    func saveGeneral(for account: String) {
        UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: "chat.instructions." + account)
    }

    func resolved(with local: Self?) -> String? {
        let inherit = local?.includeGeneral ?? true
        let explicit = local?.custom?.body ?? local?.role?.prompt
        let selected = explicit ?? (inherit ? (custom?.body ?? role?.prompt) : nil)
        let parts = [selected ?? "", inherit ? text : "", local?.text ?? ""]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: "\n\n")
    }
}
