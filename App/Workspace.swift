import Foundation

struct ChatProject: Codable, Equatable {
    var instructions = ""
    var files: [ChatAttachment] = []

    func validate() throws {
        guard instructions.utf8.count <= 32768, files.count <= ChatAttachment.maxPerMessage,
              files.allSatisfy({ $0.kind != .audio && $0.data.count <= ($0.kind == .text ? ChatAttachment.maxTextBytes : ChatAttachment.maxFileBytes) }),
              files.reduce(0, { $0 + $1.data.count }) <= ChatAttachment.maxConversationBytes else {
            throw CocoaError(.fileWriteOutOfSpace)
        }
    }
}

extension ChatHistory {
    func projectURL(_ id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString).appendingPathExtension("project")
    }

    func project(_ id: UUID) throws -> ChatProject {
        let project = try PropertyListDecoder().decode(ChatProject.self, from: Data(contentsOf: projectURL(id)))
        try project.validate()
        return project
    }

    func store(_ project: ChatProject, id: UUID) throws {
        try project.validate()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try PropertyListEncoder().encode(project).write(to: projectURL(id), options: [.atomic, .completeFileProtection])
    }

    func configure(_ project: ChatProject?, folder: String) throws {
        var index = try library()
        let old = index.projects?[folder]
        if index.projects == nil { index.projects = [:] }
        let id = UUID()
        if let project { try store(project, id: id) }
        index.projects?[folder] = project == nil ? nil : id
        do { try saveLibrary(index) }
        catch {
            if project != nil { try? FileManager.default.removeItem(at: projectURL(id)) }
            throw error
        }
        if let old { try? FileManager.default.removeItem(at: projectURL(old)) }
    }

    private var memoryURL: URL { directory.appendingPathComponent("memory.txt") }

    func memory() throws -> String {
        guard !temporary, FileManager.default.fileExists(atPath: memoryURL.path) else { return "" }
        return try String(contentsOf: memoryURL, encoding: .utf8)
    }

    func remember(_ text: String) throws {
        guard !temporary else { return }
        guard text.utf8.count <= 8192 else { throw CocoaError(.fileWriteOutOfSpace) }
        if text.isEmpty {
            if FileManager.default.fileExists(atPath: memoryURL.path) { try FileManager.default.removeItem(at: memoryURL) }
            return
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: memoryURL, options: [.atomic, .completeFileProtection])
    }

    func prepare(_ context: ChatContext, chat: ChatRecord, model: String, effort: ChatReasoningEffort?,
                 instructions: String?, draft: ChatMessage? = nil) async throws -> ChatResponseRequest {
        var copy = chat
        var input = draft
        let index = try library()
        var project = ChatProject()
        if let folder = index[chat.summary.id].folder, let id = index.projects?[folder] {
            project = try self.project(id)
        }
        if !project.files.isEmpty {
            if var message = input {
                message.attachments = project.files + message.supportedAttachments
                input = message
            } else if let last = copy.messages.indices.last, copy.messages[last].role == .user {
                copy.messages[last].attachments = project.files + copy.messages[last].supportedAttachments
            }
        }
        let memory = chat.instructions?.includeGeneral == false ? "" : try self.memory()
        let combined = [memory, project.instructions, instructions ?? ""].filter { !$0.isEmpty }.joined(separator: "\n\n")
        return try await context.request(chat: copy, model: model, effort: effort,
                                         instructions: combined.isEmpty ? nil : combined, draft: input)
    }
}
