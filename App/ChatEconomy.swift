import Foundation

struct ChatContext {
    let previousTurns: Int?
    let shorten: Bool
    var digest = false
    static let depths = [0, 1, 3, 6, 12, 24, 48, -1]
    static let budget = 6000

    static var current: ChatContext {
        let defaults = UserDefaults.standard
        let legacy = defaults.object(forKey: "chat.compactContext") as? Bool ?? true
        let depth = defaults.object(forKey: "chat.depth") as? Int ?? (legacy ? 6 : -1)
        let shorten = defaults.object(forKey: "chat.shorten") as? Bool ?? legacy
        return ChatContext(previousTurns: depth < 0 ? nil : depth, shorten: shorten, digest: defaults.bool(forKey: "chat.digest"))
    }

    // Work on a snapshot. Older pages are decoded only if they can enter the request.
    func request(chat: ChatRecord, model: String, effort: ChatReasoningEffort?, instructions: String?,
                 draft: ChatMessage? = nil) async throws -> ChatResponseRequest {
        var messages = chat.messages
        if let draft { messages.append(draft) }
        var turns = 0
        var tokens = 0
        var selected: [ChatMessage] = []
        var pending: [ChatMessage] = []
        var excerpts: [String] = []
        var summarizing = false
        var pages = chat.earlier ?? []
        outer: while true {
            for message in messages.reversed() {
                guard !message.interrupted, !message.text.isEmpty || !message.supportedAttachments.isEmpty else { continue }
                pending.append(message)
                guard message.role == .user else { continue }
                if shorten && turns > 0 {
                    let cost = pending.reduce(0) { $0 + ChatEstimate.cost($1.text, $1.supportedAttachments) }
                    if summarizing || tokens + cost > Self.budget {
                        guard digest else { break outer }
                        summarizing = true
                        // Only summarize turns inside the selected depth. Never include old files.
                        for part in pending where !part.text.isEmpty {
                            let text = part.text.prefix(600).split(whereSeparator: \.isWhitespace).joined(separator: " ")
                            let first = text.prefix(while: { !".!?".contains($0) }).prefix(160)
                            if !first.isEmpty {
                                excerpts.append((part.role == .user ? "Q: " : "A: ") + first)
                            }
                        }
                        pending.removeAll(keepingCapacity: true)
                        turns += 1
                        if excerpts.count >= 8 || previousTurns.map({ turns > $0 }) == true { break outer }
                        continue
                    }
                    tokens += cost
                }
                selected.append(contentsOf: pending)
                pending.removeAll(keepingCapacity: true)
                turns += 1
                if let previousTurns, turns > previousTurns { break outer }
            }
            try Task.checkCancellation()
            guard let page = pages.popLast() else { break }
            messages = try page.decode()
        }
        if !excerpts.isEmpty {
            let text = "[Earlier conversation excerpts]\n" + excerpts.reversed().joined(separator: "\n")
            selected.append(ChatMessage(role: .user, text: text))
        }
        return ChatResponseRequest(model: model, effort: effort, messages: selected.reversed(),
                                   instructions: instructions)
    }
}

struct ChatEstimate {
    let tokens: Int
    let hasMedia: Bool

    static func cost(_ text: String, _ attachments: [ChatAttachment]) -> Int {
        // UTF-8 length is a rough proxy, not a model-specific tokenizer.
        attachments.reduce(4 + (text.utf8.count + 3) / 4) { total, file in
            switch file.kind {
            case .text: return total + (file.data.count + file.name.utf8.count + 3) / 4 + 4
            case .image: return total + 1024
            case .pdf: return total + max(1024, file.data.count / 128)
            case .audio: return total
            }
        }
    }

    init(_ request: ChatResponseRequest, excludingDraft: Bool = false, draftFiles: Int = 0) {
        let messages = request.input.dropLast(excludingDraft ? 1 : 0)
        let overhead = ((request.instructions?.utf8.count ?? 0) + 3) / 4
        let shared = excludingDraft ? Array((request.input.last?.attachments ?? []).dropLast(draftFiles)) : []
        let extra = shared.isEmpty ? 0 : Self.cost("", shared) - 4
        tokens = messages.reduce(overhead + extra) { $0 + Self.cost($1.text, $1.attachments) }
        hasMedia = shared.contains { $0.kind == .image || $0.kind == .pdf } || messages.contains { $0.attachments.contains { $0.kind == .image || $0.kind == .pdf } }
    }

    init(history: ChatEstimate, draft: ChatMessage) {
        let files = draft.supportedAttachments
        tokens = history.tokens + Self.cost(draft.text, files)
        hasMedia = history.hasMedia || files.contains { $0.kind == .image || $0.kind == .pdf }
    }
}

struct ChatUsage: Decodable {
    let input_tokens: Int?
    let output_tokens: Int?
}

struct ChatResult {
    let text: String
    let usage: ChatUsage?
}

struct ChatStatistics: Codable {
    var replies = 0
    var reported = 0
    var input = 0
    var output = 0
    var estimatedInput = 0
    var estimatedOutput = 0

    static func load(_ account: String) -> Self {
        guard let data = UserDefaults.standard.data(forKey: "usage." + account),
              let stats = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return stats
    }

    @MainActor static func record(_ response: ChatResult, request: ChatResponseRequest, account: String) {
        var stats = load(account)
        stats.replies += 1
        if let input = response.usage?.input_tokens, let output = response.usage?.output_tokens,
           input >= 0, output >= 0 {
            stats.reported += 1
            stats.input += input
            stats.output += output
        } else {
            stats.estimatedInput += ChatEstimate(request).tokens
            stats.estimatedOutput += (response.text.utf8.count + 3) / 4
        }
        UserDefaults.standard.set(try? JSONEncoder().encode(stats), forKey: "usage." + account)
    }

    static func reset(_ account: String) { UserDefaults.standard.removeObject(forKey: "usage." + account) }
}
