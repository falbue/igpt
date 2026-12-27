import Foundation

struct ShareInbox {
    let directory: URL

    static func shared() throws -> Self {
        #if os(iOS)
        if let root = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.io.github.falbue.igpt") {
            return ShareInbox(directory: root.appendingPathComponent("Inbox", isDirectory: true))
        }
        #endif
        throw CocoaError(.fileNoSuchFile)
    }

    func enqueue(_ draft: ChatDraft) throws {
        guard !draft.text.isEmpty || !draft.attachments.isEmpty,
              draft.text.utf8.count <= ChatAttachment.maxTextBytes,
              draft.attachments.count <= ChatAttachment.maxPerMessage,
              draft.attachments.reduce(0, { $0 + $1.data.count }) <= ChatAttachment.maxConversationBytes else {
            throw CocoaError(.fileWriteOutOfSpace)
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension("draft")
        try PropertyListEncoder().encode(draft).write(to: url, options: [.atomic, .completeFileProtection])
    }

    func pending() throws -> [URL] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.creationDateKey])
            .filter { $0.pathExtension == "draft" }
            .sorted { lhs, rhs in
                let a = try? lhs.resourceValues(forKeys: [.creationDateKey]).creationDate
                let b = try? rhs.resourceValues(forKeys: [.creationDateKey]).creationDate
                return (a ?? .distantPast) < (b ?? .distantPast)
            }
    }

    func read(_ url: URL) throws -> ChatDraft {
        try PropertyListDecoder().decode(ChatDraft.self, from: Data(contentsOf: url))
    }
}
