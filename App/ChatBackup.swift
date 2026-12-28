import Foundation

// Only portable preferences. Keychain, biometric settings and notification permissions stay on the device.
struct PortableSettings: Codable {
    static let strings = ["theme", "accent", "textSize", "font", "width", "shape", "voice"]
    static let switches = ["follow", "haptics", "heatProtection", "cacheSVG", "shorten", "digest", "tool.0", "tool.1", "tool.2"]
    var labels: [String: String] = [:]
    var flags: [String: Bool] = [:]
    var depth: Int?
    var rate: Float?
    var model: String?
    var general: ChatInstructions
    var roles: [ChatInstructions.Template]
    var prompts: [ChatInstructions.Template]
    var memory: String

    init(_ history: ChatHistory) throws {
        let defaults = UserDefaults.standard
        for key in Self.strings { labels[key] = defaults.string(forKey: "chat." + key) }
        for key in Self.switches { flags[key] = defaults.object(forKey: "chat." + key) as? Bool }
        depth = defaults.object(forKey: "chat.depth") as? Int
        rate = defaults.object(forKey: "chat.rate") as? Float
        model = defaults.string(forKey: "chat.model." + history.clientID)
        general = ChatInstructions.general(for: history.clientID)
        roles = ChatInstructions.Template.list(history.clientID, roles: true)
        prompts = ChatInstructions.Template.list(history.clientID, roles: false)
        memory = try history.memory()
    }

    func apply(_ history: ChatHistory) throws {
        try history.remember(memory)
        let defaults = UserDefaults.standard
        for key in Self.strings { defaults.set(labels[key], forKey: "chat." + key) }
        for key in Self.switches { defaults.set(flags[key], forKey: "chat." + key) }
        defaults.set(depth.flatMap { ChatContext.depths.contains($0) ? $0 : nil }, forKey: "chat.depth")
        defaults.set(rate.flatMap { (0.3...0.65).contains($0) ? $0 : nil }, forKey: "chat.rate")
        defaults.set(model, forKey: "chat.model." + history.clientID)
        general.saveGeneral(for: history.clientID)
        ChatInstructions.Template.save(roles, account: history.clientID, roles: true)
        ChatInstructions.Template.save(prompts, account: history.clientID, roles: false)
    }
}

enum ChatBackup {
    private struct Header: Codable {
        let version: Int
        let settings: PortableSettings
        let folders: [String]
        let count: Int
    }
    private struct Entry: Codable {
        let chat: ChatRecord
        let draft: ChatDraft
        let item: ChatLibrary.Item
    }
    private static let invalid = CocoaError(.fileReadCorruptFile)

    // One length-prefixed binary plist per project or conversation keeps peak memory bounded.
    private static func write<T: Encodable>(_ value: T, to file: FileHandle) throws {
        let data = try PropertyListEncoder().encode(value)
        guard data.count <= 96 * 1024 * 1024 else { throw CocoaError(.fileWriteOutOfSpace) }
        var count = UInt32(data.count).bigEndian
        try file.write(contentsOf: withUnsafeBytes(of: &count) { Data($0) })
        try file.write(contentsOf: data)
    }

    private static func read<T: Decodable>(_ type: T.Type, from file: FileHandle) throws -> T {
        guard let prefix = try file.read(upToCount: 4), prefix.count == 4 else { throw invalid }
        let count = prefix.reduce(0) { ($0 << 8) | Int($1) }
        guard (1...96 * 1024 * 1024).contains(count),
              let data = try file.read(upToCount: count), data.count == count else { throw invalid }
        return try PropertyListDecoder().decode(type, from: data)
    }

    static func export(_ history: ChatHistory, to url: URL, settingsOnly: Bool) throws {
        let library = try history.library()
        let summaries = settingsOnly ? [] : try history.list()
        let folders = settingsOnly ? [] : (library.projects ?? [:]).keys.sorted()
        try Data("IGPT1".utf8).write(to: url, options: [.withoutOverwriting, .completeFileProtection])
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try write(Header(version: 1, settings: try PortableSettings(history), folders: folders, count: summaries.count), to: handle)
        for folder in folders {
            guard let id = library.projects?[folder] else { throw invalid }
            try write(history.project(id), to: handle)
        }
        for summary in summaries {
            try Task.checkCancellation()
            try write(Entry(chat: history.load(summary.id), draft: history.draft(summary.id), item: library[summary.id]), to: handle)
        }
        try handle.synchronize()
    }

    static func restore(_ history: ChatHistory, from url: URL, settingsOnly: Bool) throws -> Int {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard try handle.read(upToCount: 5) == Data("IGPT1".utf8) else { throw invalid }
        let header = try read(Header.self, from: handle)
        guard header.version == 1, (0...100000).contains(header.count),
              Set(header.folders).count == header.folders.count else { throw invalid }
        if settingsOnly {
            try header.settings.apply(history)
            return 0
        }

        var library = try history.library()
        var used = Set(library.folders)
        var mapping: [String: String] = [:]
        func distinct(_ original: String) -> String {
            if let name = mapping[original] { return name }
            var name = original
            var i = 1
            while used.contains(name) { i += 1; name = original + " (\(i))" }
            used.insert(name)
            mapping[original] = name
            return name
        }
        var created: [URL] = []
        do {
            for name in header.folders {
                let project = try read(ChatProject.self, from: handle)
                let id = UUID()
                try history.store(project, id: id)
                created.append(history.projectURL(id))
                if library.projects == nil { library.projects = [:] }
                library.projects?[distinct(name)] = id
            }
            for _ in 0..<header.count {
                try Task.checkCancellation()
                let entry = try read(Entry.self, from: handle)
                var chat = entry.chat
                guard chat.earlier == nil else { throw invalid }
                for choices in (chat.versions ?? [:]).values {
                    guard choices.paths.indices.contains(choices.selected), choices.paths[choices.selected].isEmpty else { throw invalid }
                }
                let id = UUID()
                chat.summary = .init(id: id, title: chat.summary.title, updatedAt: chat.summary.updatedAt)
                var item = entry.item
                item.folder = item.folder.map(distinct)
                library[id] = item
                try history.save(chat)
                created.append(history.file(for: id))
                try history.saveDraft(entry.draft, for: id)
                created.append(history.file(for: id).appendingPathExtension("draft"))
            }
            guard (try handle.read(upToCount: 1) ?? Data()).isEmpty else { throw invalid }
            try history.saveLibrary(library)
            return header.count
        } catch {
            for file in created { try? FileManager.default.removeItem(at: file) }
            throw error
        }
    }
}
