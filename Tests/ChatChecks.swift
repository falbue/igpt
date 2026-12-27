// Foundation-only checks. Compile with ChatHistory, ChatResponses, ChatSession and ChatCode.
import Foundation

enum AuthIssue: Error { case permission, invalidGrant }

// Control stream completion without contacting the account.
@MainActor
final class ChatGPTAuth {
    let sessions = ChatSessions()
    var requests: [[String]] = []
    var pending: [String: CheckedContinuation<String, Error>] = [:]

    func stream(model: String, effort: ChatReasoningEffort?, messages: [ChatMessage], clientID: String,
                onDelta: @MainActor (String) -> Void) async throws -> String {
        requests.append(messages.map(\.text))
        let prompt = messages.last!.text
        if prompt == "reject" { throw AuthIssue.permission }
        onDelta("partial")
        return try await withCheckedThrowingContinuation { pending[prompt] = $0 }
    }
}

@main
struct ChatChecks {
    @MainActor
    static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let history = ChatHistory(clientID: "one", root: root)
        let model = try JSONDecoder().decode(ChatModel.self, from: Data(#"{"slug":"fixture"}"#.utf8))
        let auth = ChatGPTAuth()
        var first = ChatRecord()
        first.add(ChatMessage(role: .user, text: "A"))
        var second = ChatRecord()
        second.add(ChatMessage(role: .user, text: "B"))
        try history.save(first)
        try history.save(second)
        let id = first.summary.id
        let photo = ChatAttachment(name: "pic", kind: .image, data: Data([1, 2]))
        let legacy = #"{"summary":{"id":"4B168C66-D645-48B7-845E-EACED9E62734","title":"Old","updatedAt":1},"messages":[{"role":"user","text":"old","interrupted":false}]}"#
        var old = try JSONDecoder().decode(ChatRecord.self, from: Data(legacy.utf8))
        precondition(old.versions == nil && old.messages[0].group == nil)
        old.messages[0].attachments = [photo]
        old.fork(at: 0, replacingWith: ChatMessage(role: .user, text: "new"))
        old.fork(at: 0, replacingWith: ChatMessage(role: .user, text: "newer"))
        precondition(old.choices(at: 0)?.paths.count == 3)
        for choice in [0, 1, 2, 1] {
            old = try JSONDecoder().decode(ChatRecord.self, from: JSONEncoder().encode(old))
            old.select(choice, at: 0)
            precondition(old.messages[0].text == ["old", "new", "newer"][choice])
            precondition(old.messages[0].supportedAttachments == [photo])
            precondition(old.choices(at: 0)!.paths.flatMap { $0 }.allSatisfy { $0.attachments == nil })
        }
        let draft = ChatDraft(text: "next", attachments: [photo])
        try history.saveDraft(draft, for: id)
        try history.saveDraft(ChatDraft(text: "other"), for: second.summary.id)
        let list = try history.list()
        precondition(list.count == 2)
        let otherAccount = try ChatHistory(clientID: "two", root: root).draft(id)
        precondition(otherAccount == ChatDraft())

        try ChatSession(chat: first, history: history, auth: auth).start(model)
        try ChatSession(chat: second, history: history, auth: auth).start(model)
        while auth.pending.count != 2 { await Task.yield() }
        precondition(auth.sessions.active(id, account: "two") == nil)
        let resumed = auth.sessions.active(id, account: "one")!
        precondition(resumed.partial == "partial" && resumed.draft == draft)
        resumed.start(model)
        auth.pending.removeValue(forKey: "A")!.resume(returning: "original")
        while resumed.generating { await Task.yield() }
        let saved = try history.load(id)
        precondition(saved.messages.map(\.text) == ["A", "original"] && auth.requests.count == 2)
        precondition(auth.sessions.active(id, account: "one") == nil)
        let other = auth.sessions.active(second.summary.id, account: "one")!
        other.stop()
        auth.pending.removeValue(forKey: "B")!.resume(returning: "late")
        await Task.yield()
        let stopped = try history.load(second.summary.id)
        precondition(stopped.messages.count == 2 && stopped.messages[1].interrupted && stopped.messages[1].text == "partial")

        resumed.chat.add(ChatMessage(role: .user, text: "follow up"))
        resumed.chat.add(ChatMessage(role: .assistant, text: "next answer"))
        try history.save(resumed.chat)
        resumed.start(model, replacing: 1)
        while auth.pending["A"] == nil { await Task.yield() }
        precondition(auth.requests.last == ["A"])
        auth.pending.removeValue(forKey: "A")!.resume(returning: "alternative")
        while resumed.generating { await Task.yield() }
        resumed.start(model, replacing: 1)
        resumed.stop()
        precondition(resumed.chat.messages.last?.text == "alternative")
        var branch = try history.load(id)
        precondition(branch.messages.map(\.text) == ["A", "alternative"])
        branch.fork(at: 0, replacingWith: ChatMessage(role: .user, text: "edited"))
        branch.add(ChatMessage(role: .assistant, text: "edited answer"))
        try history.save(branch)
        branch = try history.load(id)
        branch.select(0, at: 0)
        precondition(branch.messages.map(\.text) == ["A", "alternative"])
        branch.select(0, at: 1)
        precondition(branch.messages.map(\.text) == ["A", "original", "follow up", "next answer"])
        branch.select(1, at: 0)
        precondition(branch.summary.title == "edited")
        let request = ChatResponseRequest(model: "fixture", effort: nil, messages: branch.messages)
        precondition(request.input.map(\.text) == ["edited", "edited answer"])
        try history.saveDraft(ChatDraft(), for: id)
        let cleared = try history.draft(id)
        precondition(cleared == ChatDraft())
        var failed = first
        failed.add(ChatMessage(role: .user, text: "reject", attachments: [photo]))
        let rejection = try ChatSession(chat: failed, history: history, auth: auth)
        rejection.start(model, previous: first)
        while rejection.generating { await Task.yield() }
        let restored = try history.draft(id)
        precondition(restored == ChatDraft(text: "reject", attachments: [photo]))

        let memory = ChatHistory(clientID: "temp", root: root, temporary: true)
        let transient = try ChatSession(chat: first, history: memory, auth: auth)
        transient.start(model)
        while auth.pending["A"] == nil { await Task.yield() }
        auth.pending.removeValue(forKey: "A")!.resume(returning: "temporary")
        while transient.generating { await Task.yield() }
        precondition(transient.chat.messages.last?.text == "temporary")
        precondition(!FileManager.default.fileExists(atPath: memory.directory.path))

        let code = "let name = \"🌍\" // пример\nlet count = 42"
        var tokens: [String] = []
        ChatCode.highlight(code, language: "swift") { _, range in tokens.append((code as NSString).substring(with: range)) }
        precondition(tokens == ["let", "\"🌍\"", "// пример", "let", "42"])
        print("OK: parallel sessions, reattachment, cancellation, branches, drafts, payload, highlighting")
    }
}
