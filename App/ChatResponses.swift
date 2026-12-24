import Foundation

struct ChatModel: Decodable {
    let slug: String
    let displayName: String?
    let visibility: String?
    var title: String { displayName ?? slug }

    enum CodingKeys: String, CodingKey {
        case slug, visibility
        case displayName = "display_name"
    }
}

enum ChatResponseIssue: LocalizedError, Equatable {
    case usageLimit, temporarilyUnavailable, invalidRequest, ineligible, interrupted, empty, unexpected

    var errorDescription: String? {
        switch self {
        case .usageLimit: return "Достигнут лимит использования подписки ChatGPT."
        case .temporarilyUnavailable: return "ChatGPT временно недоступен. Повторите попытку позже."
        case .invalidRequest: return "Модель не приняла запрос. Попробуйте другую модель или сократите сообщение."
        case .ineligible: return "OpenAI не разрешил запрос для этого аккаунта или рабочего пространства."
        case .interrupted: return "Ответ прервался до завершения."
        case .empty: return "ChatGPT не вернул текст ответа."
        case .unexpected: return "OpenAI вернул неожиданный ответ."
        }
    }

    static func decode(code: String?, status: Int = 0) -> Error {
        switch code {
        case "subscription_sharing_usage_limit_exceeded": return Self.usageLimit
        case "subscription_sharing_usage_unavailable", "subscription_sharing_user_unavailable":
            return Self.temporarilyUnavailable
        case "subscription_sharing_unsupported_capability": return Self.invalidRequest
        case "subscription_sharing_user_not_eligible": return Self.ineligible
        case "chatpass_v2_scope_not_authorized", "chatpass_v2_invalid_authorization_context":
            return AuthIssue.permission
        default:
            switch status {
            case 400, 404, 422: return Self.invalidRequest
            case 401: return AuthIssue.invalidGrant
            case 403: return AuthIssue.permission
            case 429, 500...599: return Self.temporarilyUnavailable
            default: return Self.unexpected
            }
        }
    }
}

struct ChatServiceFailure: LocalizedError {
    let issue: Error
    let requestID: String?

    var errorDescription: String? {
        let message = (issue as? LocalizedError)?.errorDescription ?? "Не удалось выполнить запрос."
        guard let requestID else { return message }
        return message + "\nID запроса: " + requestID
    }
}

struct ChatResponseRequest: Encodable {
    struct Message: Encodable {
        let role: ChatMessage.Role
        let content: String
    }

    let model: String
    let input: [Message]
    let stream = true
    let store = false

    init(model: String, messages: [ChatMessage]) {
        self.model = model
        input = messages.filter { !$0.interrupted }.map { Message(role: $0.role, content: $0.text) }
    }
}

struct ChatResponseEvent: Decodable {
    struct Failure: Decodable { let code: String? }
    struct Response: Decodable {
        struct Item: Decodable {
            struct Part: Decodable {
                let type: String?
                let text: String?
                let refusal: String?
            }
            let content: [Part]?
        }
        let error: Failure?
        let output: [Item]?

        var text: String {
            (output ?? []).compactMap { item -> String? in
                let text = (item.content ?? []).compactMap { part -> String? in
                    switch part.type {
                    case "output_text": return part.text
                    case "refusal": return part.refusal
                    default: return nil
                    }
                }.joined()
                return text.isEmpty ? nil : text
            }.joined(separator: "\n\n")
        }
    }

    let type: String
    let delta: String?
    let code: String?
    let error: Failure?
    let response: Response?

    var failureCode: String? { code ?? error?.code ?? response?.error?.code }
}

// Keep line and event boundaries independent of URLSession chunking, including CRLF.
struct ChatEventStream {
    private var line = Data()
    private var event = Data()
    private var previousWasCR = false
    private static let dataPrefix = Data("data:".utf8)

    mutating func consume(_ byte: UInt8) throws -> Data? {
        if byte == 10 && previousWasCR {
            previousWasCR = false
            return nil
        }
        previousWasCR = byte == 13
        guard byte == 10 || byte == 13 else {
            guard line.count + event.count < 4 * 1024 * 1024 else { throw ChatResponseIssue.unexpected }
            line.append(byte)
            return nil
        }

        if line.isEmpty {
            guard !event.isEmpty else { return nil }
            let payload = event
            event.removeAll()
            return payload
        }

        if line.starts(with: Self.dataPrefix) {
            var value = line.dropFirst(Self.dataPrefix.count)
            if value.first == 32 { value = value.dropFirst() }
            if !event.isEmpty { event.append(10) }
            event.append(contentsOf: value)
        }
        line.removeAll(keepingCapacity: true)
        return nil
    }
}
