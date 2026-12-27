// Foundation-only checks. Compile with ChatHistory, ChatResponses, ChatSession and ChatCode.
import Foundation

enum AuthIssue: Error { case permission, invalidGrant }

// Control stream completion without contacting the account.
@MainActor
final class ChatGPTAuth {
    let sessions = ChatSessions()
    var receivedInstructions: [String?] = []
    var requests: [[String]] = []
    var pending: [String: CheckedContinuation<String, Error>] = [:]

    func stream(_ request: ChatResponseRequest, clientID: String,
                onDelta: @MainActor (String) -> Void) async throws -> ChatResult {
        receivedInstructions.append(request.instructions)
        requests.append(request.input.map(\.text))
        let prompt = request.input.last!.text
        if prompt == "reject" { throw AuthIssue.permission }
        onDelta("partial")
        let text = try await withCheckedThrowingContinuation { pending[prompt] = $0 }
        return ChatResult(text: text, usage: nil)
    }
}

@main
struct ChatChecks {
    @MainActor
    static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let account = UUID().uuidString
        defer { ChatStatistics.reset(account) }
        let history = ChatHistory(clientID: account, root: root)
        let model = try JSONDecoder().decode(ChatModel.self, from: Data(#"{"slug":"fixture"}"#.utf8))
        let auth = ChatGPTAuth()
        let general = ChatInstructions(role: .programmer, text: " Кратко ")
        general.saveGeneral(for: history.clientID)
        defer { UserDefaults.standard.removeObject(forKey: "chat.instructions." + history.clientID) }
        precondition(ChatInstructions.general(for: history.clientID) == general)
        precondition(ChatInstructions.general(for: "two").resolved(with: nil) == nil)
        let local = ChatInstructions(role: .teacher, text: "С примерами")
        let combined = general.resolved(with: local)
        precondition(combined == ChatInstructions.Role.teacher.prompt + "\n\nКратко\n\nС примерами")
        precondition(general.resolved(with: ChatInstructions(role: .standard)) == "Кратко")
        precondition(general.resolved(with: ChatInstructions(includeGeneral: false)) == nil)
        precondition(general.resolved(with: ChatInstructions(text: "Только здесь", includeGeneral: false)) == "Только здесь")
        precondition(general.resolved(with: ChatInstructions(role: .translator, includeGeneral: false)) == ChatInstructions.Role.translator.prompt)
        var first = ChatRecord()
        first.instructions = local
        first.add(ChatMessage(role: .user, text: "A"))
        var second = ChatRecord()
        second.add(ChatMessage(role: .user, text: "B"))
        try history.save(first)
        try history.save(second)
        let restoredSettings = try history.load(first.summary.id).instructions
        precondition(restoredSettings == local)
        for value in [combined, nil] {
            let payload = ChatResponseRequest(model: "fixture", effort: nil, messages: first.messages,
                                              instructions: value)
            let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(payload)) as! [String: Any]
            precondition(json["instructions"] as? String == value)
            precondition(payload.input.map(\.text) == ["A"])
        }
        let id = first.summary.id
        let photo = ChatAttachment(name: "pic", kind: .image, data: Data([1, 2]))
        let legacy = #"{"summary":{"id":"4B168C66-D645-48B7-845E-EACED9E62734","title":"Old","updatedAt":1},"messages":[{"role":"user","text":"old","interrupted":false}]}"#
        var old = try JSONDecoder().decode(ChatRecord.self, from: Data(legacy.utf8))
        precondition(old.instructions == nil && old.versions == nil && old.messages[0].group == nil)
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
        precondition(auth.receivedInstructions.contains(combined))
        precondition(auth.receivedInstructions.contains(general.resolved(with: nil)))
        precondition(auth.sessions.active(id, account: "two") == nil)
        let resumed = auth.sessions.active(id, account: account)!
        precondition(resumed.partial == "partial" && resumed.draft == draft)
        resumed.start(model)
        auth.pending.removeValue(forKey: "A")!.resume(returning: "original")
        while resumed.generating { await Task.yield() }
        let saved = try history.load(id)
        precondition(saved.messages.map(\.text) == ["A", "original"] && auth.requests.count == 2)
        precondition(auth.sessions.active(id, account: account) == nil)
        let other = auth.sessions.active(second.summary.id, account: account)!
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
        precondition(auth.requests.last == ["A"] && auth.receivedInstructions.last! == combined)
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
        print("OK: instructions, roles, parallel sessions, reattachment, cancellation, branches, drafts, payload, highlighting")
    }
}
