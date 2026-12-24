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
        let accountButton = UIBarButtonItem(image: UIImage(systemName: "person.crop.circle"), style: .plain,
                                            target: self, action: #selector(openAccount))
        accountButton.accessibilityLabel = "Аккаунт"
        newChatButton.accessibilityLabel = "Новый чат"
        navigationItem.rightBarButtonItems = [newChatButton, accountButton]
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "chat")
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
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
        cell.contentConfiguration = content
        cell.accessoryType = .disclosureIndicator
        cell.backgroundColor = .clear
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard let history else { return }
        do {
            let chat = try history.load(chats[indexPath.row].id)
            open(chat, history: history)
        } catch {
            showError("Не удалось открыть чат.")
        }
    }

    @objc private func createChat() {
        guard let history else { return }
        let chat = ChatRecord()
        do {
            try history.save(chat)
            open(chat, history: history)
        } catch {
            showError("Не удалось сохранить новый чат.")
        }
    }

    @objc private func openAccount() { showAccount() }

    private func open(_ chat: ChatRecord, history: ChatHistory) {
        let page = ChatViewController(chat: chat, history: history, auth: auth)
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
