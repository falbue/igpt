import UIKit

final class ChatListViewController: UITableViewController {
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
        title = "Чаты"
        auth.sessions.onChange = { [weak self] in
            guard let self, self.navigationController?.topViewController === self else { return }
            self.refreshList()
        }
        let settingsButton = UIBarButtonItem(image: UIImage(systemName: "gearshape"), style: .plain,
                                            target: self, action: #selector(openAccount))
        settingsButton.accessibilityLabel = "Настройки"
        newChatButton.accessibilityLabel = "Новый чат"
        navigationItem.rightBarButtonItems = [settingsButton, newChatButton]
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "chat")
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        refreshList()
    }

    private func refreshList() {
        tableView.backgroundColor = appBackground
        history = nil
        chats = []
        do {
            if let account = try ChatGPTAccounts.load().current {
                let history = ChatHistory(clientID: account.clientID)
                chats = try history.list()
                self.history = history
                showEmptyState(chats.isEmpty ? "Создайте первый чат кнопкой «Новый чат»." : nil)
            } else {
                showEmptyState("Войдите через ChatGPT, чтобы начать чат.")
            }
        } catch {
            showEmptyState("Не удалось открыть историю чатов.")
        }
        newChatButton.isEnabled = history != nil
        tableView.reloadData()
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        chats.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "chat", for: indexPath)
        let chat = chats[indexPath.row]
        var content = cell.defaultContentConfiguration()
        content.text = chat.title
        content.secondaryText = chat.updatedAt.formatted(date: .abbreviated, time: .shortened)
        if let history, auth.sessions.active(chat.id, account: history.clientID) != nil {
            content.secondaryText = "Генерируется ответ…"
            content.secondaryTextProperties.color = .systemBlue
        }
        cell.contentConfiguration = content
        cell.accessoryType = .disclosureIndicator
        cell.backgroundColor = .clear
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard let history else { return }
        do {
            let id = chats[indexPath.row].id
            let session = try auth.sessions.active(id, account: history.clientID)
                ?? ChatSession(chat: history.load(id), history: history, auth: auth)
            open(session)
        } catch {
            showError("Не удалось открыть чат.")
        }
    }

    @objc private func createChat() {
        guard let history else { return }
        let chat = ChatRecord()
        do {
            try history.save(chat)
            open(try ChatSession(chat: chat, history: history, auth: auth))
        } catch {
            showError("Не удалось сохранить новый чат.")
        }
    }

    @objc private func openAccount() { showAccount() }

    private func open(_ session: ChatSession) {
        let page = ChatViewController(session: session, auth: auth)
        page.hidesBottomBarWhenPushed = true
        navigationController?.pushViewController(page, animated: !UIAccessibility.isReduceMotionEnabled)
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
        alert.addAction(UIAlertAction(title: "Закрыть", style: .cancel))
        present(alert, animated: !UIAccessibility.isReduceMotionEnabled)
    }
}
