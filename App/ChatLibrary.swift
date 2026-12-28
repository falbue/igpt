import Foundation

// Keep organization independent of the conversation file updated by a running stream.
struct ChatLibrary: Codable {
    enum Location: String, Codable { case inbox, archive, trash }
    enum Filter: Equatable {
        case all, favorites, folder(String), archive, trash

        var title: String {
            switch self {
            case .all: return "Чаты".igpt
            case .favorites: return "Избранное".igpt
            case .folder(let name): return name
            case .archive: return "Архив".igpt
            case .trash: return "Корзина".igpt
            }
        }
    }

    struct Item: Codable {
        var title: String?
        var folder: String?
        var pinned = false
        var favorite = false
        var location = Location.inbox
    }

    var projects: [String: UUID]?
    private var items: [UUID: Item] = [:]
    subscript(id: UUID) -> Item {
        get { items[id] ?? Item() }
        set { items[id] = newValue }
    }

    var folders: [String] {
        Set(items.values.compactMap(\.folder) + (projects?.keys.map { $0 } ?? [])).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    mutating func forget(_ id: UUID) { items[id] = nil }

    func visible(_ summaries: [ChatRecord.Summary], filter: Filter, searching: Bool) -> [ChatRecord.Summary] {
        summaries.filter { summary in
            let item = self[summary.id]
            switch filter {
            case .all: return item.location == .inbox || (searching && item.location == .archive)
            case .favorites: return item.location == .inbox && item.favorite
            case .folder(let name): return item.location == .inbox && item.folder == name
            case .archive: return item.location == .archive
            case .trash: return item.location == .trash
            }
        }.sorted { lhs, rhs in
            let pinned = self[lhs.id].pinned
            if pinned != self[rhs.id].pinned { return pinned }
            return lhs.updatedAt > rhs.updatedAt
        }
    }
}

extension ChatHistory {
    private var libraryURL: URL { directory.appendingPathComponent("organization.plist") }

    func library() throws -> ChatLibrary {
        guard !temporary, FileManager.default.fileExists(atPath: libraryURL.path) else { return ChatLibrary() }
        return try PropertyListDecoder().decode(ChatLibrary.self, from: Data(contentsOf: libraryURL))
    }

    func saveLibrary(_ library: ChatLibrary) throws {
        guard !temporary else { return }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try PropertyListEncoder().encode(library).write(to: libraryURL,
            options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func eraseTrashed(_ id: UUID) throws {
        guard !temporary, try library()[id].location == .trash else { return }
        let chat = file(for: id)
        let draft = chat.appendingPathExtension("draft")
        if FileManager.default.fileExists(atPath: draft.path) { try FileManager.default.removeItem(at: draft) }
        try FileManager.default.removeItem(at: chat)
    }

    func matches(_ id: UUID, query: String) throws -> Bool {
        // Skip binary attachment data while decoding search candidates.
        struct Content: Decodable {
            struct Message: Decodable {
                struct Attachment: Decodable { let name: String }
                let text: String
                let attachments: [Attachment]?
                func matches(_ query: String) -> Bool {
                    text.localizedStandardContains(query) ||
                        attachments?.contains { $0.name.localizedStandardContains(query) } == true
                }
            }
            struct Versions: Decodable { let paths: [[Message]] }
            let messages: [Message]
            let earlier: [ChatRecord.Page]?
            let versions: [UUID: Versions]?
        }
        let data = try Data(contentsOf: file(for: id), options: .mappedIfSafe)
        let content = try JSONDecoder().decode(Content.self, from: data)
        for page in content.earlier ?? [] {
            try Task.checkCancellation()
            let messages = try JSONDecoder().decode([Content.Message].self, from: Data(page.json.utf8))
            if messages.contains(where: { $0.matches(query) }) { return true }
        }
        return content.messages.contains { $0.matches(query) } ||
            content.versions?.values.contains { versions in
                versions.paths.contains { $0.contains { $0.matches(query) } }
            } == true
    }
}

extension ChatHistory {
    // A nonisolated async function keeps disk reads off the UIKit main actor.
    func search(_ summaries: [ChatRecord.Summary], in library: ChatLibrary, query: String) async throws
        -> [ChatRecord.Summary] {
        try summaries.filter { summary in
            try Task.checkCancellation()
            let title = library[summary.id].title ?? summary.title
            return try title.localizedStandardContains(query) || matches(summary.id, query: query)
        }
    }
}

struct ChatStorage {
    struct Entry {
        let id: UUID
        let title: String
        let bytes: Int
        let trashed: Bool
    }

    let entries: [Entry]
    var trash: [Entry] { entries.filter(\.trashed) }
    var bytes: Int { entries.reduce(0) { $0 + $1.bytes } }
    var trashBytes: Int { trash.reduce(0) { $0 + $1.bytes } }
}

extension ChatHistory {
    func storage() async throws -> ChatStorage {
        let metadata = try library()
        let entries = try list().map { chat -> ChatStorage.Entry in
            let url = file(for: chat.id)
            let draft = url.appendingPathExtension("draft")
            let bytes = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            let draftBytes = (try? draft.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            let item = metadata[chat.id]
            return ChatStorage.Entry(id: chat.id, title: item.title ?? chat.title,
                                     bytes: bytes + draftBytes, trashed: item.location == .trash)
        }
        return ChatStorage(entries: entries.sorted { $0.bytes > $1.bytes })
    }
}
