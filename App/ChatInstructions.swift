import Foundation

struct ChatInstructions: Codable, Equatable {
    enum Role: String, Codable, CaseIterable {
        case standard, programmer, translator, teacher

        var title: String {
            switch self {
            case .standard: return "Без роли"
            case .programmer: return "Программист"
            case .translator: return "Переводчик"
            case .teacher: return "Преподаватель"
            }
        }

        var prompt: String {
            switch self {
            case .standard: return ""
            case .programmer: return "Отвечай как программист. Предлагай рабочий код, объясняй важные решения и показывай, как проверить результат."
            case .translator: return "Переводи текст на запрошенный язык, сохраняя смысл, тон и форматирование. Если язык неясен, уточни его. По умолчанию возвращай только перевод."
            case .teacher: return "Объясняй как преподаватель. Учитывай уровень собеседника, разбирай сложные идеи по шагам и приводи примеры."
            }
        }
    }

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
        let selected = local?.role ?? (inherit ? role : nil)
        let parts = [selected?.prompt ?? "", inherit ? text : "", local?.text ?? ""]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: "\n\n")
    }
}
