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

    // A group identifies alternative continuations starting at this message.
    var group: UUID? = nil
    var bookmarked: Bool?

    static func quotation(_ source: String) -> String {
        source.components(separatedBy: .newlines).map { "> " + $0 }.joined(separator: "\n") + "\n\n"
    }

    var continuation: ChatMessage? {
        guard role == .assistant, interrupted, !text.isEmpty else { return nil }
        return ChatMessage(role: .user, text: Self.quotation(String(text.suffix(1600))) +
            "Продолжи прерванный ответ с места остановки, не повторяя написанное.".igpt)
    }

    // Keep reading history created in 0.3.0 without sending its old recordings.
    var supportedAttachments: [ChatAttachment] { (attachments ?? []).filter { $0.kind != .audio } }
}

struct ChatRecord: Codable {
    struct Summary: Codable {
        let id: UUID
        var title: String
        var updatedAt: Date
    }

    var summary = Summary(id: UUID(), title: "Новый чат".igpt, updatedAt: Date())
    var model: String?
    var instructions: ChatInstructions?
    var messages: [ChatMessage] = []

    // Encoded pages keep older attachments and messages out of the decoded tail.
    struct Page: Codable {
        let json: String
        let attachmentBytes: Int

        init(_ slice: ArraySlice<ChatMessage>) throws {
            json = String(decoding: try JSONEncoder().encode(Array(slice)), as: UTF8.self)
            attachmentBytes = slice.reduce(0) { total, message in
                total + message.supportedAttachments.reduce(0) { $0 + $1.data.count }
            }
        }

        func decode() throws -> [ChatMessage] {
            try JSONDecoder().decode([ChatMessage].self, from: Data(json.utf8))
        }
    }

    var earlier: [Page]?
    static let pageSize = 32

    mutating func pack() throws {
        var offset = 0
        while messages.count - offset > Self.pageSize * 2 {
            var end = offset + Self.pageSize
            if messages[end].role == .assistant { end += 1 }
            let page = try Page(messages[offset..<end])
            if earlier == nil { earlier = [] }
            earlier?.append(page)
            offset = end
        }
        if offset > 0 { messages.removeFirst(offset) }
    }

    mutating func prepend(_ page: [ChatMessage]) {
        earlier?.removeLast()
        if earlier?.isEmpty == true { earlier = nil }
        messages.insert(contentsOf: page, at: 0)
    }

    mutating func expand() throws {
        guard let earlier else { return }
        let prefix = try earlier.flatMap { try $0.decode() }
        messages.insert(contentsOf: prefix, at: 0)
        self.earlier = nil
    }

    struct Versions: Codable {
        var selected: Int
        // The selected continuation lives in messages. Its slot stays empty.
        var paths: [[ChatMessage]]
    }
    var versions: [UUID: Versions]?

    func choices(at index: Int) -> Versions? {
        guard messages.indices.contains(index), let key = messages[index].group else { return nil }
        return versions?[key]
    }

    func branch(through index: Int) throws -> ChatRecord {
        var copy = self
        copy.messages = Array(messages.prefix(index + 1))
        try copy.expand()
        copy.versions = nil
        for i in copy.messages.indices { copy.messages[i].group = nil }
        copy.summary = Summary(id: UUID(), title: "Ветка · ".igpt + summary.title, updatedAt: Date())
        try copy.pack()
        return copy
    }

    mutating func fork(at index: Int, replacingWith message: ChatMessage) {
        let key = messages[index].group ?? UUID()
        var choices = versions?[key] ?? Versions(selected: 0, paths: [[]])
        let sharedFiles = messages[index].attachments
        messages[index].group = key
        choices.paths[choices.selected] = Array(messages[index...])
        // Editing changes text only. Keep shared files once, on the selected message.
        choices.paths[choices.selected][0].attachments = nil
        choices.selected = choices.paths.count
        choices.paths.append([])
        if versions == nil { versions = [:] }
        versions?[key] = choices
        messages.removeSubrange(index...)
        var replacement = message
        replacement.group = key
        replacement.attachments = sharedFiles
        add(replacement)
    }

    mutating func select(_ number: Int, at index: Int) {
        guard var choices = choices(at: index), let key = messages[index].group,
              choices.paths.indices.contains(number), !choices.paths[number].isEmpty else { return }
        choices.paths[choices.selected] = Array(messages[index...])
        choices.paths[number][0].attachments = messages[index].attachments
        choices.paths[choices.selected][0].attachments = nil
        messages.removeSubrange(index...)
        for message in choices.paths[number] { add(message) }
        choices.paths[number] = []
        choices.selected = number
        versions?[key] = choices
    }

    mutating func add(_ message: ChatMessage) {
        if earlier == nil && messages.isEmpty && message.role == .user {
            let text = message.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            summary.title = String((text.isEmpty ? message.attachments?.first?.name ?? "Новый чат".igpt : text).prefix(64))
        }
        messages.append(message)
        summary.updatedAt = Date()
    }
}

struct ChatDraft: Codable, Equatable {
    var text = ""
    var attachments: [ChatAttachment] = []
}

struct ChatHistory {
    let clientID: String
    let directory: URL
    let temporary: Bool

    init(clientID: String, root: URL = FileManager.default.urls(for: .applicationSupportDirectory,
                                                                  in: .userDomainMask)[0], temporary: Bool = false) {
        self.temporary = temporary
        self.clientID = clientID
        directory = root.appendingPathComponent("Chats", isDirectory: true)
            .appendingPathComponent(Data(clientID.utf8).base64EncodedString()
                .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "+", with: "-"),
                                    isDirectory: true)
    }

    func list() throws -> [ChatRecord.Summary] {
        guard !temporary else { return [] }
        let files: [URL]
        do {
            files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil,
                                                                 options: .skipsHiddenFiles)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return []
        }
        struct Entry: Decodable { let summary: ChatRecord.Summary }
        return try files.filter { $0.pathExtension == "json" }.map { file in
            try JSONDecoder().decode(Entry.self, from: Data(contentsOf: file, options: .mappedIfSafe)).summary
        }.sorted { $0.updatedAt > $1.updatedAt }
    }

    func load(_ id: UUID) throws -> ChatRecord {
        var chat = try read(id)
        try chat.expand()
        return chat
    }

    private func read(_ id: UUID) throws -> ChatRecord {
        try JSONDecoder().decode(ChatRecord.self, from: Data(contentsOf: file(for: id), options: .mappedIfSafe))
    }

    func recent(_ id: UUID) async throws -> ChatRecord {
        var chat = try read(id)
        try chat.pack()
        return chat
    }

    func save(_ chat: ChatRecord) throws {
        guard !temporary else { return }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var stored = chat
        try stored.pack()
        try JSONEncoder().encode(stored).write(to: file(for: chat.summary.id),
                                             options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    // Separate files prevent a draft edit from overwriting a completed response.
    func draft(_ id: UUID) throws -> ChatDraft {
        guard !temporary else { return ChatDraft() }
        let url = file(for: id).appendingPathExtension("draft")
        guard FileManager.default.fileExists(atPath: url.path) else { return ChatDraft() }
        return try JSONDecoder().decode(ChatDraft.self, from: Data(contentsOf: url))
    }

    func saveDraft(_ draft: ChatDraft, for id: UUID) throws {
        guard !temporary else { return }
        let url = file(for: id).appendingPathExtension("draft")
        if draft == ChatDraft() {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            return
        }
        try JSONEncoder().encode(draft).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func file(for id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString).appendingPathExtension("json")
    }
}

extension String {
    var igpt: String { NSLocalizedString(self, comment: "") }
}
