import AppIntents
import UIKit

@available(iOS 16.0, *)
struct NewChatIntent: AppIntent {
    static var title: LocalizedStringResource = "Новый чат"
    static var openAppWhenRun: Bool = true

    @MainActor func perform() async throws -> some IntentResult {
        (UIApplication.shared.delegate as? AppDelegate)?.request(.new)
        return .result()
    }
}

struct ScanChatIntent: AppIntent {
    static var title: LocalizedStringResource = "Текст с фото"
    static var openAppWhenRun: Bool = true

    @MainActor func perform() async throws -> some IntentResult {
        (UIApplication.shared.delegate as? AppDelegate)?.request(.scan)
        return .result()
    }
}

struct TranslateChatIntent: AppIntent {
    static var title: LocalizedStringResource = "Открыть переводчик"
    static var openAppWhenRun: Bool = true

    @MainActor func perform() async throws -> some IntentResult {
        (UIApplication.shared.delegate as? AppDelegate)?.request(.translator)
        return .result()
    }
}

struct ChatShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: NewChatIntent(), phrases: ["Новый чат в \(.applicationName)"],
                    shortTitle: "Новый чат", systemImageName: "square.and.pencil")
        AppShortcut(intent: ScanChatIntent(), phrases: ["Распознай текст в \(.applicationName)"],
                    shortTitle: "Текст с фото", systemImageName: "text.viewfinder")
        AppShortcut(intent: TranslateChatIntent(), phrases: ["Открой переводчик в \(.applicationName)"],
                    shortTitle: "Переводчик", systemImageName: "globe")
    }
}
