import Foundation

enum AuthIssue: Error { case permission, invalidGrant }

@main
struct EconomyChecks {
    @MainActor static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let account = UUID().uuidString
        let history = ChatHistory(clientID: account, root: root)
        defer { try? FileManager.default.removeItem(at: root); ChatStatistics.reset(account) }
        var chat = ChatRecord()
        let id = chat.summary.id
        let photo = ChatAttachment(name: "test.jpg", kind: .image, data: Data([1, 2, 3]))
        for n in 0..<120 {
            chat.add(ChatMessage(role: .user, text: "Q\(n)", attachments: n == 0 ? [photo] : nil))
            chat.add(ChatMessage(role: .assistant, text: "Ответ \(n)"))
        }
        let title = chat.summary.title
        try FileManager.default.createDirectory(at: history.directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(chat).write(to: history.file(for: id))
        let legacy = try await history.recent(id)
        precondition(legacy.messages.count < 65 && legacy.earlier != nil)
        try history.save(legacy)
        let tail = try await history.recent(id)
        precondition((32...64).contains(tail.messages.count))
        precondition(tail.earlier!.reduce(0) { $0 + $1.attachmentBytes } == 3)
        let full = try history.load(id)
        precondition(full.messages.map(\.text) == chat.messages.map(\.text))
        let found = try history.matches(id, query: "test.jpg")
        precondition(found && full.messages.first?.supportedAttachments == [photo])
        let storage = try await history.storage()
        precondition(storage.bytes > 0 && storage.trashBytes == 0)
        let draft = ChatMessage(role: .user, text: "new")
        for depth in ChatContext.depths {
            let context = ChatContext(previousTurns: depth < 0 ? nil : depth, shorten: false)
            let request = try await context.request(chat: tail, model: "test", effort: nil, instructions: "role", draft: draft)
            let count = depth < 0 ? 120 : depth
            precondition(request.input.count == count * 2 + 1 && request.input.last?.text == "new")
            if count > 0 { precondition(request.input.first?.text == "Q\(120-count)") }
            precondition(ChatEstimate(request).hasMedia == (depth == -1))
            let base = ChatEstimate(request, excludingDraft: true)
            precondition(ChatEstimate(history: base, draft: draft).tokens == ChatEstimate(request).tokens)
        }
        var branch = tail
        let position = chat.messages.count - branch.messages.count
        branch.fork(at: 0, replacingWith: ChatMessage(role: .user, text: "edited"))
        precondition(branch.summary.title == title)
        try history.save(branch)
        var loaded = try await history.recent(id)
        while let page = loaded.earlier?.last { loaded.prepend(try page.decode()) }
        precondition(loaded.messages.count == position + 1)
        loaded.select(0, at: position)
        precondition(loaded.messages.map(\.text) == chat.messages.map(\.text))
        let long = String(repeating: "тест", count: 5000)
        chat.add(ChatMessage(role: .user, text: "large"))
        chat.add(ChatMessage(role: .assistant, text: long))
        chat.add(ChatMessage(role: .user, text: "recent"))
        chat.add(ChatMessage(role: .assistant, text: "kept"))
        let context = ChatContext(previousTurns: nil, shorten: true)
        let request = try await context.request(chat: chat, model: "m", effort: nil, instructions: "role",
                                                draft: ChatMessage(role: .user, text: long))
        precondition(request.input.map(\.text) == ["recent", "kept", long])
        precondition(request.instructions == "role" && ChatEstimate(request).tokens > 6000)
        let data = Data(#"{"type":"response.completed","response":{"usage":{"input_tokens":123,"output_tokens":45},"output":[]}}"#.utf8)
        let event = try JSONDecoder().decode(ChatResponseEvent.self, from: data)
        ChatStatistics.record(ChatResult(text: "OK", usage: event.response?.usage), request: request, account: account)
        ChatStatistics.record(ChatResult(text: "done", usage: nil), request: request, account: account)
        let stats = ChatStatistics.load(account)
        precondition(stats.replies == 2 && stats.reported == 1 && stats.input == 123 && stats.output == 45)
        precondition(stats.estimatedInput == ChatEstimate(request).tokens && stats.estimatedOutput == 1)
        ChatStatistics.reset(account)
        precondition(ChatStatistics.load(account).replies == 0)
        print("OK: 240 messages, tail \(tail.messages.count), paging, branch recovery, search, storage, all depths, trimming, usage")
    }
}
