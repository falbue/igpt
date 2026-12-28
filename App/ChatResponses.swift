import Foundation

enum ChatReasoningEffort: String, Codable, CaseIterable {
    case none, minimal, low, medium, high, xhigh, max
}

struct ChatModel: Decodable {
    private struct ReasoningLevel: Decodable {
        let effort: String?
    }

    let slug: String
    let visibility: String?
    let displayName: String?
    private var instant = false
    var selectionID: String { instant ? "local:instant" : slug }
    var title: String {
        guard instant else { return slug }
        let level = efforts.first.map { " · " + $0.rawValue } ?? ""
        return "Instant · " + slug + level
    }

    static func choices(_ catalog: [ChatModel]) -> [ChatModel] {
        let named = catalog.first {
            ($0.slug + " " + ($0.displayName ?? "")).lowercased()
                .split(whereSeparator: { !$0.isLetter }).contains("instant")
        }
        let fast = [ChatReasoningEffort.none, .minimal, .low].lazy.compactMap { level in
            catalog.first { $0.efforts.first == level && $0.slug == "gpt-6.2-sol" }
                ?? catalog.first { $0.efforts.first == level }
        }.first
        guard var preset = named ?? fast else { return catalog }
        preset.instant = true
        return [preset] + catalog
    }

    let efforts: [ChatReasoningEffort]

    enum CodingKeys: String, CodingKey {
        case slug, visibility
        case displayName = "display_name"
        case reasoningLevels = "supported_reasoning_levels"
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        slug = (try? values.decode(String.self, forKey: .slug)) ?? ""
        displayName = try? values.decode(String.self, forKey: .displayName)
        visibility = try? values.decode(String.self, forKey: .visibility)
        let advertised = (try? values.decode([ReasoningLevel].self, forKey: .reasoningLevels))
            .map { $0.compactMap { $0.effort }.compactMap(ChatReasoningEffort.init(rawValue:)) }
        // The Responses API documents these levels for these exact model IDs.
        let documented: [ChatReasoningEffort]
        switch slug {
        case "gpt-6.2-sol", "gpt-6.2-astra", "gpt-6.3-astra":
            documented = [.low, .medium, .high, .xhigh, .max]
        default:
            documented = []
        }
        let supported = advertised ?? documented
        efforts = ChatReasoningEffort.allCases.filter { supported.contains($0) }
    }
}

enum ChatResponseIssue: LocalizedError, Equatable {
    case usageLimit, temporarilyUnavailable, invalidRequest, ineligible, interrupted, empty
    case invalidStream, malformedEvent, unexpected

    var errorDescription: String? {
        switch self {
        case .usageLimit: return "Достигнут лимит использования подписки ChatGPT.".igpt
        case .temporarilyUnavailable: return "ChatGPT временно недоступен. Повторите попытку позже.".igpt
        case .invalidRequest: return "ChatGPT не принял запрос. Попробуйте другую модель, уменьшите сообщение или уберите вложение.".igpt
        case .ineligible: return "OpenAI не разрешил запрос для этого аккаунта или рабочего пространства.".igpt
        case .interrupted: return "Ответ прервался до завершения.".igpt
        case .empty: return "ChatGPT не вернул текст ответа.".igpt
        case .invalidStream: return "OpenAI не открыл поток текстового ответа.".igpt
        case .malformedEvent: return "Не удалось прочитать событие в потоке ответа OpenAI.".igpt
        case .unexpected: return "OpenAI не смог выполнить запрос.".igpt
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
    let status: Int

    var errorDescription: String? {
        let message = (issue as? LocalizedError)?.errorDescription ?? "Не удалось выполнить запрос.".igpt
        let details = requestID.map { String(format: "HTTP %@ · ID запроса: %@".igpt, String(describing: status), String(describing: $0)) } ?? "HTTP \(status)"
        return message + "\n" + details
    }
}

struct ChatResponseRequest: Encodable {
    struct Reasoning: Encodable {
        let effort: ChatReasoningEffort
    }

    struct Message: Encodable {
        let role: ChatMessage.Role
        let text: String
        let attachments: [ChatAttachment]

        private enum CodingKeys: String, CodingKey { case role, content }

        func encode(to encoder: Encoder) throws {
            var fields = encoder.container(keyedBy: CodingKeys.self)
            try fields.encode(role, forKey: .role)
            guard !attachments.isEmpty else {
                try fields.encode(text, forKey: .content)
                return
            }
            var parts = [[String: String]]()
            if !text.isEmpty { parts.append(["type": "input_text", "text": text]) }
            for item in attachments {
                switch item.kind {
                case .image:
                    parts.append(["type": "input_image", "detail": "auto",
                                  "image_url": "data:image/jpeg;base64," + item.data.base64EncodedString()])
                case .pdf:
                    parts.append(["type": "input_file", "filename": item.name,
                                  "file_data": "data:application/pdf;base64," + item.data.base64EncodedString()])
                case .audio: break
                case .text:
                    let contents = String(decoding: item.data, as: UTF8.self)
                    parts.append(["type": "input_text", "text": "Вложение: \(item.name)\n\(contents)"])
                }
            }
            try fields.encode(parts, forKey: .content)
        }
    }

    let model: String
    let instructions: String?
    let reasoning: Reasoning?
    let input: [Message]
    let stream = true
    let store = false

    init(model: String, effort: ChatReasoningEffort?, messages: [ChatMessage],
         instructions: String? = nil) {
        self.instructions = instructions
        self.model = model
        reasoning = effort.map { Reasoning(effort: $0) }
        input = messages.compactMap { message in
            guard !message.interrupted else { return nil }
            let attachments = message.role == .user ? message.supportedAttachments : []
            guard !message.text.isEmpty || !attachments.isEmpty else { return nil }
            return Message(role: message.role, text: message.text, attachments: attachments)
        }
    }
}

struct ChatResponseEvent: Decodable {
    struct Annotation: Decodable {
        let type: String?
        let url: String?
    }

    // Some responses provide URLs only as annotations, either streamed or in the final payload.
    func displayText(deltas: String, streamed: [Annotation]) -> String {
        let final = response?.text ?? ""
        let body = final.isEmpty ? deltas : final
        var sources: [String] = []
        var seen = Set<URL>()
        func add(_ citation: Annotation) {
            guard citation.type == "url_citation", let raw = citation.url,
                  let url = ChatLinks.url(raw), url.scheme?.lowercased() != "mailto",
                  seen.insert(url).inserted, !body.contains(raw), !body.contains(url.absoluteString) else { return }
            sources.append("<" + url.absoluteString + ">")
        }
        for item in response?.output ?? [] {
            for part in item.content ?? [] where part.type == "output_text" {
                for annotation in part.annotations ?? [] { add(annotation) }
            }
        }
        for annotation in streamed { add(annotation) }
        return ([body] + sources).filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    struct Failure: Decodable {
        let code: String?

        private enum CodingKeys: String, CodingKey { case code }

        init(from decoder: Decoder) throws {
            if let value = try? decoder.singleValueContainer().decode(String.self) {
                code = value
            } else {
                code = try? decoder.container(keyedBy: CodingKeys.self).decode(String.self, forKey: .code)
            }
        }
    }

    struct Response: Decodable {
        struct Item: Decodable {
            struct Part: Decodable {
                let type: String?
                let text: String?
                let refusal: String?
                let annotations: [Annotation]?

                private enum CodingKeys: String, CodingKey { case type, text, refusal, annotations }

                init(from decoder: Decoder) throws {
                    let fields = try decoder.container(keyedBy: CodingKeys.self)
                    type = try? fields.decode(String.self, forKey: .type)
                    text = try? fields.decode(String.self, forKey: .text)
                    refusal = try? fields.decode(String.self, forKey: .refusal)
                    annotations = try? fields.decode([Annotation].self, forKey: .annotations)
                }
            }
            let content: [Part]?

            private enum CodingKeys: String, CodingKey { case content }

            init(from decoder: Decoder) throws {
                let values = try decoder.container(keyedBy: CodingKeys.self)
                content = try? values.decode([Part].self, forKey: .content)
            }
        }
        let error: Failure?
        let output: [Item]?
        let usage: ChatUsage?

        private enum CodingKeys: String, CodingKey { case error, output, usage }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            error = try? values.decode(Failure.self, forKey: .error)
            output = try? values.decode([Item].self, forKey: .output)
            usage = try? values.decode(ChatUsage.self, forKey: .usage)
        }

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
    let annotation: Annotation?
    let code: String?
    let error: Failure?
    let response: Response?

    private enum CodingKeys: String, CodingKey { case type, delta, code, error, response, annotation }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        type = try values.decodeIfPresent(String.self, forKey: .type)
            ?? (values.contains(.error) || values.contains(.code) ? "error" : "")
        delta = try? values.decode(String.self, forKey: .delta)
        annotation = type == "response.output_text.annotation.added" ? try? values.decode(Annotation.self, forKey: .annotation) : nil
        code = try? values.decode(String.self, forKey: .code)
        error = try? values.decode(Failure.self, forKey: .error)
        switch type {
        case "response.completed", "response.failed", "response.incomplete":
            response = try? values.decode(Response.self, forKey: .response)
        default:
            response = nil
        }
    }

    var failureCode: String? { code ?? error?.code ?? response?.error?.code }
}

// Keep line and event boundaries independent of URLSession chunking, including CRLF.
struct ChatEventStream {
    private var line = Data()
    private var event = Data()
    private var previousWasCR = false
    private static let dataPrefix = Data("data:".utf8)

    static func accepts(contentType: String?) -> Bool {
        guard let contentType else { return true }
        let mediaType = contentType.components(separatedBy: ";")[0]
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return mediaType.isEmpty || mediaType == "text/event-stream"
    }

    mutating func consume(_ byte: UInt8) throws -> Data? {
        if byte == 10 && previousWasCR {
            previousWasCR = false
            return nil
        }
        previousWasCR = byte == 13
        guard byte == 10 || byte == 13 else {
            guard line.count + event.count < 4 * 1024 * 1024 else { throw ChatResponseIssue.malformedEvent }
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
