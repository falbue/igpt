import Foundation

@main
struct SmartChatChecks {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let account = UUID().uuidString
        let history = ChatHistory(clientID: account, root: root)
        defer {
            try? FileManager.default.removeItem(at: root)
            for key in ["roles.", "prompts."] { UserDefaults.standard.removeObject(forKey: key + account) }
        }
        typealias Template = ChatInstructions.Template
        let role = Template(name: "Автор", body: "Пиши кратко", symbol: "pencil")
        let prompt = Template(name: "Итог", body: "Подведи итог", symbol: "star")
        Template.save([role], account: account, roles: true)
        Template.save([prompt], account: account, roles: false)
        precondition(Template.list(account, roles: true) == [role])
        precondition(Template.list(account, roles: false) == [prompt])
        precondition(Template.list(account + ".other", roles: true).isEmpty)
        let global = ChatInstructions(custom: role, text: "На русском")
        precondition(global.resolved(with: nil) == "Пиши кратко\n\nНа русском")
        precondition(global.resolved(with: ChatInstructions(role: .standard)) == "На русском")
        precondition(global.resolved(with: ChatInstructions(includeGeneral: false)) == nil)
        precondition(ChatInstructions(role: .teacher).resolved(with: global) == "Пиши кратко\n\nНа русском")
        var record = ChatRecord()
        record.instructions = global
        for n in 0..<90 {
            record.add(ChatMessage(role: .user, text: "Тема \(n)"))
            record.add(ChatMessage(role: .assistant, text: "Ответ \(n)", bookmarked: n == 1 || n == 86))
        }
        record.fork(at: 179, replacingWith: ChatMessage(role: .assistant, text: "Замена", interrupted: true))
        let continuation = record.messages.last?.continuation
        precondition(continuation?.role == .user && continuation?.text.hasPrefix("> Замена\n\n") == true)
        precondition(record.messages[1].continuation == nil)
        precondition(ChatMessage.quotation("один\nдва") == "> один\n> два\n\n")
        try record.pack()
        precondition(record.earlier != nil)
        let end = record.messages.count - 1
        let copy = try record.branch(through: end)
        precondition(copy.summary.id != record.summary.id && copy.instructions == global)
        precondition(copy.versions == nil && copy.messages.last?.group == nil)
        try history.save(copy)
        let loaded = try history.load(copy.summary.id)
        precondition(loaded.messages.count == 180)
        precondition(loaded.messages.filter { $0.bookmarked == true }.map(\.text) == ["Ответ 1", "Ответ 86"])
        var earlier = try record.branch(through: end - 3)
        try earlier.expand()
        precondition(earlier.messages.count == 177 && earlier.messages.last?.text == "Тема 88")
        record.select(0, at: end)
        precondition(record.messages.last?.text == "Ответ 89" && loaded.messages.last?.text == "Замена")
        let old = try JSONDecoder().decode(ChatMessage.self, from: Data(#"{"role":"user","text":"old","interrupted":false}"#.utf8))
        precondition(old.bookmarked == nil)
        print("OK: 180 messages, independent branches, bookmarks, old JSON, quoting, continuation, custom roles and prompt isolation")
    }
}
