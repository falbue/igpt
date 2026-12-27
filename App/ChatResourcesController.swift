import UIKit

final class ChatResourcesController: UITableViewController {
    private let history: ChatHistory
    private let auth: ChatGPTAuth
    private var storage: ChatStorage?
    private var stats = ChatStatistics()
    private var loadTask: Task<Void, Never>?
    private var cleared = false
    private var readFailed = false

    init(account: String, auth: ChatGPTAuth) {
        history = ChatHistory(clientID: account)
        self.auth = auth
        super.init(style: .insetGrouped)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Статистика и память"
        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .refresh,
                                                            target: self, action: #selector(refresh))
        refresh()
    }

    @objc private func refresh() {
        loadTask?.cancel()
        stats = ChatStatistics.load(history.clientID)
        readFailed = false
        storage = nil
        tableView.reloadData()
        let history = self.history
        loadTask = Task { [weak self] in
            let result = try? await history.storage()
            guard !Task.isCancelled, let self else { return }
            self.storage = result
            self.readFailed = result == nil
            self.tableView.reloadData()
        }
    }

    private func size(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    override func numberOfSections(in tableView: UITableView) -> Int { 4 }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch section {
        case 0: return 5
        case 1: return 2
        case 2: return storage == nil ? 1 : 3
        default: return storage?.entries.count ?? 0
        }
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        ["Этот аккаунт в igpt", "Кеш приложения", "Хранилище аккаунта", "Чаты по размеру"][section]
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        switch section {
        case 0:
            return "С версии 0.7.0 учитываются завершённые ответы обычных чатов. Порядок чисел — вход и выход. Для ответов без данных сервера показана отдельная оценка. Остаток подписки здесь не рассчитывается."
        case 1: return "Очистка удаляет кеш предпросмотра SVG, диаграмм Mermaid и сетевых ответов. Чаты, черновики и настройки сохраняются."
        case 2: return "Размер включает вложения, все ветки, черновики и корзину. Нажмите на чат ниже, чтобы переместить его в корзину или восстановить."
        default: return nil
        }
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "resource")
            ?? UITableViewCell(style: .subtitle, reuseIdentifier: "resource")
        var content = cell.defaultContentConfiguration()
        content.textProperties.numberOfLines = 2
        cell.accessoryView = nil
        cell.selectionStyle = .none
        func action(_ title: String, destructive: Bool = false) {
            content.text = title
            content.textProperties.color = destructive ? .systemRed : view.tintColor
            cell.selectionStyle = .default
        }
        switch (indexPath.section, indexPath.row) {
        case (0, 0): content.text = "Ответов — " + stats.replies.formatted()
        case (0, 1): content.text = "С данными сервера — " + stats.reported.formatted()
        case (0, 2):
            content.text = "Токены по данным сервера"
            content.secondaryText = "\(stats.input.formatted()) / \(stats.output.formatted())"
        case (0, 3):
            content.text = "Оценка для остальных ответов"
            content.secondaryText = "≈ \(stats.estimatedInput.formatted()) / \(stats.estimatedOutput.formatted())"
        case (0, _): action("Сбросить статистику", destructive: true)
        case (1, 0):
            content.text = "Кешировать SVG и Mermaid"
            let toggle = UISwitch()
            toggle.isOn = ChatPreferences.cacheSVG
            toggle.addAction(UIAction { [weak toggle] _ in
                guard let toggle else { return }
                ChatPreferences.cacheSVG = toggle.isOn
                if !toggle.isOn { ChatSVGPreview.clearCache() }
            }, for: .valueChanged)
            cell.accessoryView = toggle
        case (1, _): action(cleared ? "Кеш очищен · очистить снова" : "Очистить кеш")
        case (2, _):
            if let storage {
                switch indexPath.row {
                case 0: content.text = "Все чаты — " + size(storage.bytes)
                case 1: content.text = "Корзина — " + size(storage.trashBytes)
                default:
                    if storage.trash.isEmpty { content.text = "Корзина пуста" }
                    else { action("Очистить корзину", destructive: true) }
                }
            } else { content.text = readFailed ? "Не удалось прочитать историю" : "Подсчёт размера…" }
        default:
            if let entry = storage?.entries[indexPath.row] {
                content.text = entry.title
                content.secondaryText = size(entry.bytes) + (entry.trashed ? " · В корзине" : "")
                cell.selectionStyle = .default
            }
        }
        cell.contentConfiguration = content
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        switch (indexPath.section, indexPath.row) {
        case (0, 4):
            confirm("Сбросить счётчики этого аккаунта?", button: "Сбросить") {
                ChatStatistics.reset(self.history.clientID)
            }
        case (1, 1):
            auth.clearNetworkCache()
            ChatSVGPreview.clearCache()
            cleared = true
            tableView.reloadData()
        case (2, 2):
            guard let trash = storage?.trash, !trash.isEmpty else { return }
            confirm("Удалить навсегда чаты из корзины (\(trash.count)), их вложения и черновики?", button: "Удалить") {
                var metadata = try self.history.library()
                for entry in trash where metadata[entry.id].location == .trash {
                    self.auth.sessions.active(entry.id, account: self.history.clientID)?.stop()
                    try self.history.eraseTrashed(entry.id)
                    metadata.forget(entry.id)
                    try self.history.saveLibrary(metadata)
                }
            }
        case (3, _):
            guard let entry = storage?.entries[indexPath.row] else { return }
            confirm(entry.title, button: entry.trashed ? "Восстановить" : "В корзину", destructive: false) {
                var metadata = try self.history.library()
                metadata[entry.id].location = entry.trashed ? .inbox : .trash
                try self.history.saveLibrary(metadata)
            }
        default: break
        }
    }

    private func confirm(_ title: String, button: String, destructive: Bool = true, change: @escaping () throws -> Void) {
        let dialog = UIAlertController(title: title, message: nil, preferredStyle: .alert)
        dialog.addAction(UIAlertAction(title: "Отмена", style: .cancel))
        dialog.addAction(UIAlertAction(title: button, style: destructive ? .destructive : .default) { [weak self] _ in
            guard let self else { return }
            do { try change() }
            catch {
                let errorDialog = UIAlertController(title: "Не удалось завершить операцию", message: nil, preferredStyle: .alert)
                errorDialog.addAction(UIAlertAction(title: "Закрыть", style: .cancel))
                self.present(errorDialog, animated: true)
            }
            self.refresh()
        })
        present(dialog, animated: true)
    }
}
