import Foundation

@main
struct LibraryChecks {
    static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let history = ChatHistory(clientID: "account", root: root)
        let temporary = ChatHistory(clientID: "private", root: root, temporary: true)
        var chat = ChatRecord()
        let id = chat.summary.id
        let image = ChatAttachment(name: "report.jpg", kind: .image, data: Data([1, 2, 3]))
        chat.add(ChatMessage(role: .user, text: "Разбор", attachments: [image]))
        chat.add(ChatMessage(role: .assistant, text: "Предыдущая версия"))
        chat.fork(at: 1, replacingWith: ChatMessage(role: .assistant, text: "Синий кит 🐋"))
        let draft = ChatDraft(text: "draft", attachments: [image])
        try temporary.save(chat)
        try temporary.saveDraft(draft, for: id)
        try temporary.saveLibrary(ChatLibrary())
        precondition(!FileManager.default.fileExists(atPath: temporary.directory.path))
        try history.save(chat)
        try history.saveDraft(draft, for: id)
        var second = ChatRecord()
        second.add(ChatMessage(role: .user, text: "Другое"))
        try history.save(second)
        var library = try history.library()
        library[id].title = "План"
        library[id].folder = "Работа"
        library[id].favorite = true
        library[id].pinned = true
        try history.saveLibrary(library)
        chat.add(ChatMessage(role: .user, text: "Дальше"))
        try history.save(chat)
        library = try history.library()
        let list = try history.list()
        let other = try ChatHistory(clientID: "other", root: root).library()
        precondition(other.folders.isEmpty && library.folders == ["Работа"])
        precondition(library.visible(list.reversed(), filter: .all, searching: false).first?.id == id)
        for filter in [ChatLibrary.Filter.favorites, .folder("Работа")] {
            precondition(library.visible(list, filter: filter, searching: false).map(\.id) == [id])
        }
        for word in ["план", "СИНИЙ", "предыдущая", "report.jpg", "🐋"] {
            let result = try await history.search(list, in: library, query: word)
            precondition(result.map(\.id) == [id])
        }
        for format in ChatExport.allCases {
            let text = format.transcript(chat, title: library[id].title!)
            precondition(text.contains("Синий кит 🐋") && text.contains("report.jpg") && text.contains("План"))
            precondition(!text.contains("Предыдущая") && !text.contains("draft"))
            precondition(text.hasPrefix("# ") == (format == .md))
        }
        library[id].location = .archive
        precondition(library.visible(list, filter: .all, searching: false).count == 1)
        precondition(library.visible(list, filter: .all, searching: true).count == 2)
        precondition(library.visible(list, filter: .archive, searching: false).first?.id == id)
        library[id].location = .trash
        precondition(library.visible(list, filter: .all, searching: true).count == 1)
        precondition(library.visible(list, filter: .trash, searching: false).first?.id == id)
        library[id].location = .inbox
        try history.saveLibrary(library)
        try history.eraseTrashed(id)
        let restored = try history.load(id)
        precondition(restored.messages.count == 3)
        library[id].location = .trash
        try history.saveLibrary(library)
        try history.eraseTrashed(id)
        let remaining = try history.list()
        let removedDraft = try history.draft(id)
        precondition(remaining.count == 1 && remaining.first?.id == second.summary.id && removedDraft == ChatDraft())
        print("OK: temporary storage, account isolation, pin, favorites, folder, search, archive, trash, restore, export text")
    }
}
