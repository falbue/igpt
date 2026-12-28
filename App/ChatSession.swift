import Foundation

@MainActor
final class ChatSessions {
    private var running: [UUID: ChatSession] = [:]
    var onChange: (() -> Void)?

    func active(_ id: UUID, account: String) -> ChatSession? {
        guard let session = running[id], session.history.clientID == account else { return nil }
        return session
    }

    var busy: Bool { !running.isEmpty }

    func stopAll() {
        for session in Array(running.values) { session.stop() }
    }

    fileprivate func started(_ session: ChatSession) {
        running[session.chat.summary.id] = session
        onChange?()
    }

    fileprivate func ended(_ session: ChatSession) {
        running[session.chat.summary.id] = nil
        onChange?()
    }
}

@MainActor
final class ChatSession {
    let history: ChatHistory
    private let auth: ChatGPTAuth
    var chat: ChatRecord
    var draft: ChatDraft
    private(set) var partial = ""
    private var task: Task<Void, Never>?
    private var original: ChatRecord?
    private var rejectedDraft: ChatRecord?
    var generating: Bool { task != nil }
    #if os(iOS)
    private var status: GenerationStatus?
    var isVisible: (() -> Bool)?
    #endif
    var onDelta: (() -> Void)?
    var onFinish: ((Error?, Bool) -> Void)?

    init(chat: ChatRecord, history: ChatHistory, auth: ChatGPTAuth) throws {
        self.chat = chat
        self.history = history
        self.auth = auth
        draft = try history.draft(chat.summary.id)
    }

    func start(_ model: ChatModel, replacing index: Int? = nil, previous: ChatRecord? = nil) {
        guard !generating else { return }
        if let index {
            original = chat
            chat.messages.removeSubrange(index...)
        }
        rejectedDraft = previous
        let snapshot = chat
        let context = ChatContext.current
        let instructions = ChatInstructions.general(for: history.clientID).resolved(with: chat.instructions)
        task = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            do {
                let request = try await history.prepare(context, chat: snapshot, model: model.slug,
                                                        effort: model.efforts.first, instructions: instructions)
                try Task.checkCancellation()
                let result = try await auth.stream(request, clientID: history.clientID) { [weak self] delta in
                    guard let self, !Task.isCancelled else { return }
                    self.partial.append(delta)
                    self.onDelta?()
                }
                guard !Task.isCancelled else { return }
                partial = result.text
                if !history.temporary {
                    ChatStatistics.record(result, request: request, account: history.clientID)
                }
                finish(error: nil, stopped: false)
            } catch {
                guard !Task.isCancelled else { return }
                finish(error: error, stopped: false)
            }
        }
        #if os(iOS)
        if !history.temporary {
            status = GenerationStatus()
            status?.begin()
        }
        #endif
        auth.sessions.started(self)
    }

    func prepend(_ messages: [ChatMessage]) {
        chat.prepend(messages)
        original?.prepend(messages)
        rejectedDraft?.prepend(messages)
    }

    func stop() {
        guard let task else { return }
        task.cancel()
        finish(error: nil, stopped: true)
    }

    private func finish(error: Error?, stopped: Bool) {
        var failure = error
        let index = chat.messages.count
        if let original { chat = original }
        do {
            if !partial.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let reply = ChatMessage(role: .assistant, text: partial, interrupted: stopped || error != nil)
                if original != nil { chat.fork(at: index, replacingWith: reply) }
                else { chat.add(reply) }
                try history.save(chat)
            } else if error != nil, let previous = rejectedDraft, let sent = chat.messages.last {
                draft.text = [sent.text, draft.text].filter { !$0.isEmpty }.joined(separator: "\n")
                draft.attachments = sent.supportedAttachments
                try history.saveDraft(draft, for: chat.summary.id)
                try history.save(previous)
                chat = previous
            }
        } catch {
            failure = error
        }
        original = nil
        rejectedDraft = nil
        partial = ""
        task = nil
        #if os(iOS)
        if let failure { Diagnostics.record(failure) }
        status?.finish(success: !stopped && failure == nil, visible: isVisible?() ?? false)
        status = nil
        #endif
        auth.sessions.ended(self)
        onFinish?(failure, stopped)
    }
}
