import Foundation

enum AuthIssue: Error { case permission, invalidGrant }

@main
struct ReleaseChecks {
    static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let first = ChatHistory(clientID: UUID().uuidString, root: root)
        let second = ChatHistory(clientID: UUID().uuidString, root: root)
        let defaults = UserDefaults.standard
        let keys = (PortableSettings.strings + PortableSettings.switches + ["rate", "depth"]).map { "chat." + $0 }
        let original = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, original) { defaults.set(value, forKey: key) }
            for account in [first.clientID, second.clientID] {
                for prefix in ["roles.", "prompts.", "chat.model.", "chat.instructions."] { defaults.removeObject(forKey: prefix + account) }
            }
            try? FileManager.default.removeItem(at: root)
        }
        let attachment = ChatAttachment(name: "plan.txt", kind: .text, data: Data("project".utf8))
        let project = ChatProject(instructions: "Use the plan", files: [attachment])
        try first.configure(project, folder: "Work")
        try first.remember("Use metric units")
        var chat = ChatRecord()
        let id = chat.summary.id
        var library = try first.library()
        library[id].folder = "Work"
        library[id].pinned = true
        try first.saveLibrary(library)
        for i in 1...80 {
            chat.add(ChatMessage(role: .user, text: "Q \(i)"))
            chat.add(ChatMessage(role: .assistant, text: "A \(i)"))
        }
        chat.fork(at: 159, replacingWith: ChatMessage(role: .assistant, text: "New", bookmarked: true))
        chat.add(ChatMessage(role: .user, text: "Important fact. " + String(repeating: "abc", count: 10000)))
        chat.add(ChatMessage(role: .assistant, text: "OK"))
        chat.add(ChatMessage(role: .user, text: "Now"))
        try first.save(chat)
        let draft = ChatDraft(text: "unsent", attachments: [attachment])
        try first.saveDraft(draft, for: id)
        try chat.pack()
        let policy = ChatContext(previousTurns: 1, shorten: true, digest: true)
        let request = try await first.prepare(policy, chat: chat, model: "test", effort: nil, instructions: "Local")
        precondition(request.instructions == "Use metric units\n\nUse the plan\n\nLocal")
        precondition(request.input.count == 2 && request.input.first!.text.contains("Important fact"))
        precondition(!request.input.first!.text.contains("Q 80") && request.input.last?.attachments == [attachment])
        precondition(chat.messages.last?.attachments == nil)
        let temp = ChatHistory(clientID: first.clientID, root: root, temporary: true)
        let isolated = try await temp.prepare(policy, chat: chat, model: "test", effort: nil, instructions: nil)
        precondition(isolated.instructions == nil && isolated.input.last!.attachments.isEmpty)
        let minimal = try await first.prepare(ChatContext(previousTurns: 0, shorten: true, digest: true),
                                              chat: chat, model: "test", effort: nil, instructions: nil)
        precondition(minimal.input.count == 1)
        let archive = root.appendingPathComponent("copy.igpt")
        let settings = root.appendingPathComponent("settings.igpt")
        defaults.set("one", forKey: "chat.theme")
        try ChatBackup.export(first, to: archive, settingsOnly: false)
        try ChatBackup.export(first, to: settings, settingsOnly: true)
        defaults.set("two", forKey: "chat.theme")
        try second.configure(ChatProject(instructions: "original"), folder: "Work")
        try second.save(ChatRecord())
        let bad = root.appendingPathComponent("bad.igpt")
        try (Data(contentsOf: archive) + Data([1])).write(to: bad)
        do {
            _ = try ChatBackup.restore(second, from: bad, settingsOnly: false)
            fatalError("accepted corrupt backup")
        } catch {}
        let after = try second.list()
        let initialFolders = try second.library().folders
        precondition(after.count == 1 && initialFolders == ["Work"])
        let count = try ChatBackup.restore(second, from: archive, settingsOnly: false)
        let restored = try second.list().first { $0.id != after[0].id }!
        let restoredLibrary = try second.library()
        let item = restoredLibrary[restored.id]
        let copied = try second.load(restored.id)
        let restoredDraft = try second.draft(restored.id)
        let recovered = try second.project(restoredLibrary.projects!["Work (2)"]!)
        precondition(count == 1 && restored.id != id && item.pinned && item.folder == "Work (2)")
        precondition(recovered == project && restoredDraft == draft)
        precondition(copied.messages.count == 163 && copied.messages[159].bookmarked == true && copied.choices(at: 159) != nil)
        precondition(defaults.string(forKey: "chat.theme") == "two")
        let size = try ChatBackup.restore(second, from: settings, settingsOnly: true)
        let memory = try second.memory()
        precondition(size == 0 && memory == "Use metric units" && defaults.string(forKey: "chat.theme") == "one")
        try second.remember("")
        try second.configure(nil, folder: "Work")
        let cleared = try second.memory()
        let folders = try second.library().folders
        precondition(cleared.isEmpty && folders == ["Work (2)"])
        print("OK: digest, depth, project context, private chat, settings, memory, restore, rollback, collision, draft and branches")
    }
}
