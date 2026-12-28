import UIKit

final class ChatListViewController: UITableViewController, UISearchResultsUpdating {
    var onReady: (() -> Void)?
    private let search = UISearchController(searchResultsController: nil)
    private var exportFolder: URL?
    private var presenter: UIViewController { search.isActive ? search : self }
    private var opening: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private var library = ChatLibrary()
    private var filter = ChatLibrary.Filter.all
    private var summaries: [ChatRecord.Summary] = []
    private lazy var filters = UIBarButtonItem(image: UIImage(systemName: "folder"), style: .plain,
                                               target: nil, action: nil)
    private lazy var temporary = UIBarButtonItem(image: UIImage(systemName: "bubble.left.and.bubble.right"),
                                                 style: .plain, target: self, action: #selector(startTemporary))
    private let auth: ChatGPTAuth
    private let showAccount: () -> Void
    private var history: ChatHistory?
    private var chats: [ChatRecord.Summary] = []
    private lazy var newChatButton = UIBarButtonItem(barButtonSystemItem: .add, target: self,
                                                     action: #selector(createChat))

    init(auth: ChatGPTAuth, showAccount: @escaping () -> Void) {
        self.auth = auth
        self.showAccount = showAccount
        super.init(style: .plain)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Чаты".igpt
        search.searchResultsUpdater = self
        search.obscuresBackgroundDuringPresentation = false
        search.searchBar.placeholder = "Поиск по чатам".igpt
        navigationItem.searchController = search
        navigationItem.hidesSearchBarWhenScrolling = false
        definesPresentationContext = true
        filters.accessibilityLabel = "Разделы и папки".igpt
        navigationItem.leftBarButtonItem = filters
        temporary.accessibilityLabel = "Временный чат".igpt
        auth.sessions.onChange = { [weak self] in
            guard let self, self.navigationController?.topViewController === self else { return }
            self.refreshList()
        }
        let settingsButton = UIBarButtonItem(image: UIImage(systemName: "gearshape"), style: .plain,
                                            target: self, action: #selector(openAccount))
        settingsButton.accessibilityLabel = "Настройки".igpt
        newChatButton.accessibilityLabel = "Новый чат".igpt
        navigationItem.rightBarButtonItems = [settingsButton, temporary, newChatButton]
        NotificationCenter.default.addObserver(self, selector: #selector(updateInbox),
                                               name: UIApplication.didBecomeActiveNotification, object: nil)
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "chat")
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        refreshList()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        DispatchQueue.main.async { [weak self] in self?.onReady?() }
    }

    private func refreshList() {
        tableView.backgroundColor = appBackground
        let lastAccount = history?.clientID
        searchTask?.cancel()
        history = nil
        chats = []
        summaries = []
        library = ChatLibrary()
        do {
            if let account = try ChatGPTAccounts.load().current {
                let storage = ChatHistory(clientID: account.clientID)
                if account.clientID != lastAccount {
                    filter = .all
                    search.searchBar.text = nil
                }
                library = try storage.library()
                summaries = try storage.list()
                history = storage
                applyFilter()
            } else {
                filter = .all
                title = "Чаты".igpt
                search.searchBar.text = nil
                filters.menu = nil
                tableView.backgroundView = StartView(title: "Добро пожаловать в igpt".igpt,
                    detail: "История хранится на этом iPhone. Сообщения и вложения передаются OpenAI при отправке. Для начала подключите подписку ChatGPT.".igpt,
                    button: "Войти через ChatGPT".igpt) { [weak self] in self?.openAccount() }
            }
        } catch {
            showEmptyState("Не удалось открыть историю чатов.".igpt)
        }
        for item in [newChatButton, temporary, filters] { item.isEnabled = history != nil }
        search.searchBar.isUserInteractionEnabled = history != nil
        updateInbox()
        tableView.reloadData()
    }

    private func applyFilter() {
        if case .folder(let name) = filter, !library.folders.contains(name) { filter = .all }
        title = filter.title
        let folders = library.folders.map { ChatLibrary.Filter.folder($0) }
        let options: [ChatLibrary.Filter] = [.all, .favorites] + folders + [.archive, .trash]
        var actions = options.map { option in
            UIAction(title: option.title, state: option == filter ? .on : .off) { [weak self] _ in
                self?.filter = option
                self?.applyFilter()
            }
        }
        if case .folder(let name) = filter, let history {
            actions.insert(UIAction(title: "Настроить проект".igpt, image: UIImage(systemName: "folder.badge.gearshape")) { [weak self] _ in
                do {
                    let page = try WorkspaceEditor(history: history, folder: name)
                    self?.navigationController?.pushViewController(page, animated: true)
                } catch { self?.showError("Не удалось открыть проект.".igpt) }
            }, at: 0)
        }
        filters.menu = UIMenu(children: actions)
        updateSearchResults(for: search)
    }

    func updateSearchResults(for searchController: UISearchController) {
        searchTask?.cancel()
        guard let history else { return }
        let query = (searchController.searchBar.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let candidates = library.visible(summaries, filter: filter, searching: !query.isEmpty)
        guard !query.isEmpty else { display(candidates, searching: false); return }
        let metadata = library
        let visibleIDs = Set(candidates.map(\.id))
        chats.removeAll { !visibleIDs.contains($0.id) }
        showEmptyState(nil)
        tableView.reloadData()
        searchTask = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: 240_000_000)
                let results = try await history.search(candidates, in: metadata, query: query)
                try Task.checkCancellation()
                self?.display(results, searching: true)
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled { self?.showError("Не удалось прочитать переписку для поиска.".igpt) }
            }
        }
    }

    private func display(_ results: [ChatRecord.Summary], searching: Bool) {
        chats = results
        let empty = searching ? "Ничего не найдено.".igpt : "Здесь пока нет чатов.".igpt
        if chats.isEmpty && !searching && filter == .all {
            tableView.backgroundView = StartView(title: "Начните разговор".igpt,
                detail: "Пишите сообщения, прикрепляйте файлы или распознавайте текст с фото.".igpt,
                button: "Новый чат".igpt) { [weak self] in self?.createChat() }
        } else { showEmptyState(chats.isEmpty ? empty : nil) }
        tableView.reloadData()
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        chats.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "chat", for: indexPath)
        let chat = chats[indexPath.row]
        var content = cell.defaultContentConfiguration()
        let item = library[chat.id]
        content.text = item.title ?? chat.title
        content.textProperties.numberOfLines = 1
        var details = [String]()
        if item.pinned { details.append("Закреплён".igpt) }
        if item.favorite { details.append("★") }
        if let folder = item.folder { details.append(library.projects?[folder] == nil ? folder : "▣ " + folder) }
        if item.location == .archive { details.append("Архив".igpt) }
        details.append(chat.updatedAt.formatted(date: .abbreviated, time: .shortened))
        if let history, auth.sessions.active(chat.id, account: history.clientID) != nil {
            details = ["Генерируется ответ…".igpt]
            content.secondaryTextProperties.color = .systemBlue
        }
        content.secondaryText = details.joined(separator: " · ")
        cell.contentConfiguration = content
        let more = UIButton(type: .system)
        more.frame.size = CGSize(width: 44, height: 44)
        more.setImage(UIImage(systemName: "ellipsis.circle"), for: .normal)
        more.accessibilityLabel = "Действия с чатом".igpt
        more.menu = actions(for: chat)
        more.showsMenuAsPrimaryAction = true
        cell.accessoryView = more
        cell.backgroundColor = .clear
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard let history else { return }
        let id = chats[indexPath.row].id
        guard library[id].location != .trash else {
            confirmRestore(id)
            return
        }
        opening?.cancel()
        if let active = auth.sessions.active(id, account: history.clientID) {
            open(active)
            return
        }
        opening = Task { [weak self] in
            do {
                let chat = try await history.recent(id)
                guard let self, !Task.isCancelled, self.history?.clientID == history.clientID,
                      self.library[id].location != .trash, self.navigationController?.topViewController === self,
                      self.presentedViewController == nil || self.search.isActive else { return }
                self.open(try ChatSession(chat: chat, history: history, auth: self.auth))
            } catch {
                if !Task.isCancelled { self?.showError("Не удалось открыть чат.".igpt) }
            }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        opening?.cancel()
    }

    @objc private func createChat() { launch(.new) }

    func launch(_ route: ChatRoute) {
        guard let history else {
            showError("Сначала войдите через ChatGPT в настройках.".igpt)
            return
        }
        if route == .temporary { startTemporary(); return }
        var chat = ChatRecord()
        if let role = ChatInstructions.Role(rawValue: route.rawValue) {
            chat.summary.title = role.title
            chat.instructions = ChatInstructions(role: role)
        }
        do {
            try history.save(chat)
            if case .folder(let name) = filter { change(chat.summary.id) { $0.folder = name } }
            open(try ChatSession(chat: chat, history: history, auth: auth), scan: route == .scan)
        } catch {
            showError("Не удалось сохранить новый чат.".igpt)
        }
    }

    @objc private func openAccount() { showAccount() }

    private func open(_ session: ChatSession, scan: Bool = false) {
        let page = ChatViewController(session: session, auth: auth, customTitle: library[session.chat.summary.id].title)
        page.scanOnOpen = scan
        page.hidesBottomBarWhenPushed = true
        if search.isActive { search.isActive = false }
        navigationController?.pushViewController(page, animated: !UIAccessibility.isReduceMotionEnabled)
    }

    override func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath)
        -> UISwipeActionsConfiguration? {
        let chat = chats[indexPath.row]
        let id = chat.id
        guard library[id].location != .trash else { return nil }
        let rename = UIContextualAction(style: .normal, title: "Имя".igpt) { [weak self] _, _, done in
            done(true)
            self?.enterName(chat, folder: false)
        }
        rename.image = UIImage(systemName: "pencil")
        rename.backgroundColor = .systemBlue
        let trash = UIContextualAction(style: .destructive, title: "В корзину".igpt) { [weak self] _, _, done in
            done(true)
            self?.change(id) { $0.location = .trash }
        }
        trash.image = UIImage(systemName: "trash")
        let config = UISwipeActionsConfiguration(actions: [rename, trash])
        config.performsFirstActionWithFullSwipe = false
        return config
    }

    private func showEmptyState(_ text: String?) {
        guard let text else {
            tableView.backgroundView = nil
            return
        }
        let container = UIView()
        let label = bodyLabel(text)
        label.textAlignment = .center
        label.textColor = .secondaryLabel
        container.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            label.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 24),
            label.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -24)
        ])
        tableView.backgroundView = container
    }

    private func showError(_ message: String) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Закрыть".igpt, style: .cancel))
        presenter.present(alert, animated: !UIAccessibility.isReduceMotionEnabled)
    }
}

private extension ChatListViewController {
    @objc func startTemporary() {
        guard let history else { return }
        let dialog = UIAlertController(title: "Временный чат".igpt,
            message: "Переписка и черновик не сохранятся на устройстве. При выходе из чата ответ остановится. Запросы передаются OpenAI.".igpt, preferredStyle: .alert)
        dialog.addAction(UIAlertAction(title: "Отмена".igpt, style: .cancel))
        dialog.addAction(UIAlertAction(title: "Начать".igpt, style: .default) { [weak self] _ in
            guard let self else { return }
            let memory = ChatHistory(clientID: history.clientID, temporary: true)
            do { open(try ChatSession(chat: ChatRecord(), history: memory, auth: auth)) }
            catch { showError("Не удалось начать временный чат.".igpt) }
        })
        presenter.present(dialog, animated: true)
    }

    func change(_ id: UUID, _ update: (inout ChatLibrary.Item) -> Void) {
        guard let history else { return }
        var copy = library
        update(&copy[id])
        do {
            try history.saveLibrary(copy)
            library = copy
            applyFilter()
        } catch { showError("Не удалось сохранить изменения.".igpt) }
    }

    func actions(for chat: ChatRecord.Summary) -> UIMenu {
        let id = chat.id
        let item = library[id]
        func action(_ label: String, _ symbol: String, destructive: Bool = false,
                    _ perform: @escaping (ChatListViewController) -> Void) -> UIAction {
            UIAction(title: label, image: UIImage(systemName: symbol),
                     attributes: destructive ? .destructive : []) { [weak self] _ in
                if let self { perform(self) }
            }
        }
        if item.location == .trash {
            return UIMenu(children: [
                action("Восстановить".igpt, "arrow.uturn.backward") { $0.change(id) { $0.location = .inbox } },
                action("Удалить навсегда".igpt, "trash", destructive: true) { $0.confirmDeletion(chat) }
            ])
        }

        var folders = library.folders.map { name in
            action(name, item.folder == name ? "checkmark" : "folder") { $0.change(id) { $0.folder = name } }
        }
        folders.append(action("Новая папка".igpt, "folder.badge.plus") { $0.enterName(chat, folder: true) })
        if item.folder != nil {
            folders.append(action("Убрать из папки".igpt, "folder.badge.minus") { $0.change(id) { $0.folder = nil } })
        }
        let archived = item.location == .archive
        let formats = ChatExport.allCases.map { format in
            action(format == .md ? "Markdown" : format.rawValue.uppercased(), "doc") { $0.export(chat, as: format) }
        }
        return UIMenu(children: [
            action(item.pinned ? "Открепить".igpt : "Закрепить".igpt, item.pinned ? "pin.slash" : "pin") {
                $0.change(id) { $0.pinned.toggle() }
            },
            action(item.favorite ? "Убрать из избранного".igpt : "В избранное".igpt, item.favorite ? "star.slash" : "star") {
                $0.change(id) { $0.favorite.toggle() }
            },
            action("Настроить проект".igpt, "folder.badge.gearshape") { controller in
                guard let name = item.folder, let history = controller.history else {
                    controller.enterName(chat, folder: true)
                    return
                }
                do {
                    let page = try WorkspaceEditor(history: history, folder: name)
                    controller.navigationController?.pushViewController(page, animated: true)
                } catch { controller.showError("Не удалось открыть проект.".igpt) }
            },
            action("Переименовать".igpt, "pencil") { $0.enterName(chat, folder: false) },
            UIMenu(title: "Переместить в папку".igpt, image: UIImage(systemName: "folder"), children: folders),
            UIMenu(title: "Экспорт".igpt, image: UIImage(systemName: "square.and.arrow.up"), children: formats),
            action(archived ? "Вернуть из архива".igpt : "В архив".igpt, "archivebox") {
                $0.change(id) { $0.location = archived ? .inbox : .archive }
            },
            action("В корзину".igpt, "trash", destructive: true) { $0.change(id) { $0.location = .trash } }
        ])
    }

    func enterName(_ chat: ChatRecord.Summary, folder: Bool) {
        let dialog = UIAlertController(title: folder ? "Новая папка".igpt : "Название чата".igpt, message: nil, preferredStyle: .alert)
        let title = library[chat.id].title ?? chat.title
        dialog.addTextField {
            $0.placeholder = "Название".igpt
            if !folder { $0.text = title }
        }
        dialog.addAction(UIAlertAction(title: "Отмена".igpt, style: .cancel))
        dialog.addAction(UIAlertAction(title: "Сохранить".igpt, style: .default) { [weak self, weak dialog] _ in
            guard let text = dialog?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty else { return }
            let name = String(text.prefix(80))
            self?.change(chat.id) {
                if folder { $0.folder = name } else { $0.title = name }
            }
            if folder, let self, let history = self.history, self.library[chat.id].folder == name {
                do {
                    let page = try WorkspaceEditor(history: history, folder: name)
                    self.navigationController?.pushViewController(page, animated: true)
                } catch { self.showError("Не удалось открыть проект.".igpt) }
            }
        })
        presenter.present(dialog, animated: true)
    }

    func confirmRestore(_ id: UUID) {
        let alert = UIAlertController(title: "Восстановить чат?".igpt, message: "Чат вернётся в основной список.".igpt, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Отмена".igpt, style: .cancel))
        alert.addAction(UIAlertAction(title: "Восстановить".igpt, style: .default) { [weak self] _ in
            self?.change(id) { $0.location = .inbox }
        })
        presenter.present(alert, animated: true)
    }

    func confirmDeletion(_ chat: ChatRecord.Summary) {
        guard let history else { return }
        let id = chat.id
        let alert = UIAlertController(title: "Удалить чат навсегда?".igpt,
            message: "Переписка, все варианты, вложения и черновик будут удалены с устройства.".igpt, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Отмена".igpt, style: .cancel))
        alert.addAction(UIAlertAction(title: "Удалить".igpt, style: .destructive) { [weak self] _ in
            guard let self, self.library[id].location == .trash else { return }
            self.auth.sessions.active(id, account: history.clientID)?.stop()
            do {
                try history.eraseTrashed(id)
                self.library.forget(id)
                try history.saveLibrary(self.library)
                self.refreshList()
            } catch { self.showError("Не удалось завершить удаление.".igpt) }
        })
        presenter.present(alert, animated: true)
    }
}

extension ChatListViewController: UIDocumentPickerDelegate {
    private func export(_ summary: ChatRecord.Summary, as format: ChatExport) {
        guard let history, exportFolder == nil else { return }
        let title = library[summary.id].title ?? summary.title
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let cleanName = title.components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.controlCharacters))
            .joined(separator: "-")
        let name = cleanName.utf8.count <= 160 && !cleanName.isEmpty ? cleanName : String(summary.id.uuidString.prefix(8))
        let url = folder.appendingPathComponent("igpt-" + name + "." + format.rawValue)
        exportFolder = folder
        Task { [weak self] in
            do {
                try await Task.detached(priority: .userInitiated) {
                    let chat = try history.load(summary.id)
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                            attributes: [.protectionKey: FileProtectionType.complete])
                    try format.write(chat, title: title, to: url)
                }.value
                guard let self, self.history?.clientID == history.clientID,
                      self.navigationController?.topViewController === self, self.view.window != nil else {
                    try? FileManager.default.removeItem(at: folder)
                    self?.exportFolder = nil
                    return
                }
                let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
                picker.delegate = self
                self.presenter.present(picker, animated: true)
            } catch {
                try? FileManager.default.removeItem(at: folder)
                self?.exportFolder = nil
                self?.showError("Не удалось экспортировать чат.".igpt)
            }
        }
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { clearExport() }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { clearExport() }

    private func clearExport() {
        if let exportFolder { try? FileManager.default.removeItem(at: exportFolder) }
        exportFolder = nil
    }
}

private extension ChatListViewController {
    @objc func updateInbox() {
        guard history != nil, let inbox = try? ShareInbox.shared(),
              let items = try? inbox.pending(), !items.isEmpty else {
            tableView.tableHeaderView = nil
            return
        }
        let button = UIButton(configuration: .tinted())
        button.configuration?.image = UIImage(systemName: "tray.and.arrow.down")
        button.configuration?.imagePadding = 8
        button.configuration?.title = String(format: "Импортировать · %@".igpt, String(describing: items.count))
        button.frame = CGRect(x: 0, y: 0, width: tableView.bounds.width, height: 52)
        button.addTarget(self, action: #selector(importShared), for: .touchUpInside)
        tableView.tableHeaderView = button
    }

    @objc func importShared() {
        guard let history, let inbox = try? ShareInbox.shared(),
              let url = try? inbox.pending().first else { updateInbox(); return }
        let alert = UIAlertController(title: "Импортировать черновик?".igpt,
                                      message: "Первый материал из очереди откроется в новом чате текущего аккаунта.".igpt,
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Открыть".igpt, style: .default) { [weak self] _ in
            guard let self, self.history?.clientID == history.clientID else { return }
            do {
                let draft = try inbox.read(url)
                var chat = ChatRecord()
                chat.summary.title = "Из «Поделиться»".igpt
                try history.save(chat)
                try history.saveDraft(draft, for: chat.summary.id)
                let session = try ChatSession(chat: chat, history: history, auth: self.auth)
                try FileManager.default.removeItem(at: url)
                self.updateInbox()
                self.open(session)
            } catch { self.showError("Не удалось импортировать материал.".igpt) }
        })
        alert.addAction(UIAlertAction(title: "Удалить из очереди".igpt, style: .destructive) { [weak self] _ in
            do { try FileManager.default.removeItem(at: url); self?.updateInbox() }
            catch { self?.showError("Не удалось удалить черновик.".igpt) }
        })
        alert.addAction(UIAlertAction(title: "Отмена".igpt, style: .cancel))
        presenter.present(alert, animated: true)
    }
}
