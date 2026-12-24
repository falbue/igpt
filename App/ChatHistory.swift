import Foundation

struct ChatAttachment: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case image, pdf, text, audio }

    static let maxFileBytes = 5 * 1024 * 1024
    static let maxConversationBytes = 12 * 1024 * 1024
    static let maxTextBytes = 128 * 1024
    static let maxPerMessage = 4

    let name: String
    let kind: Kind
    let data: Data
}

struct ChatMessage: Codable {
    enum Role: String, Codable {
        case user, assistant
    }

    let role: Role
    let text: String
    var interrupted = false
    var attachments: [ChatAttachment]? = nil

    // Keep reading history created in 0.3.0 without sending its old recordings.
    var supportedAttachments: [ChatAttachment] { (attachments ?? []).filter { $0.kind != .audio } }
}

struct ChatRecord: Codable {
    struct Summary: Codable {
        let id: UUID
        var title: String
        var updatedAt: Date
    }

    var summary = Summary(id: UUID(), title: "Новый чат", updatedAt: Date())
    var model: String?
    var messages: [ChatMessage] = []

    mutating func add(_ message: ChatMessage) {
        if messages.isEmpty && message.role == .user {
            let text = message.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            summary.title = String((text.isEmpty ? message.attachments?.first?.name ?? "Новый чат" : text).prefix(64))
        }
        messages.append(message)
        summary.updatedAt = Date()
    }
}

struct ChatHistory {
    let clientID: String
    private let directory: URL

    init(clientID: String, root: URL = FileManager.default.urls(for: .applicationSupportDirectory,
                                                                  in: .userDomainMask)[0]) {
        self.clientID = clientID
        directory = root.appendingPathComponent("Chats", isDirectory: true)
            .appendingPathComponent(Data(clientID.utf8).base64EncodedString()
                .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "+", with: "-"),
                                    isDirectory: true)
    }

    func list() throws -> [ChatRecord.Summary] {
        let files: [URL]
        do {
            files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil,
                                                                 options: .skipsHiddenFiles)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return []
        }
        struct Entry: Decodable { let summary: ChatRecord.Summary }
        return try files.filter { $0.pathExtension == "json" }.map { file in
            try JSONDecoder().decode(Entry.self, from: Data(contentsOf: file)).summary
        }.sorted { $0.updatedAt > $1.updatedAt }
    }

    func load(_ id: UUID) throws -> ChatRecord {
        try JSONDecoder().decode(ChatRecord.self, from: Data(contentsOf: file(for: id)))
    }

    func save(_ chat: ChatRecord) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(chat).write(to: file(for: chat.summary.id),
                                             options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private func file(for id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString).appendingPathExtension("json")
    }
}
