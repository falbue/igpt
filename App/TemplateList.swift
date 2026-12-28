import UIKit

final class TemplateList: UITableViewController {
    typealias Item = ChatInstructions.Template
    private let account: String
    private let roles: Bool
    private var items: [Item]
    var insert: ((String) -> Void)?

    init(account: String, roles: Bool) {
        self.account = account
        self.roles = roles
        items = Item.list(account, roles: roles)
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.backgroundColor = groupedBackground
        tableView.keyboardDismissMode = .interactive
        title = roles ? "Мои роли".igpt : "Промпты".igpt
        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .add, target: self, action: #selector(create))
        if insert != nil {
            navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .cancel, target: self, action: #selector(close))
        }
    }

    @objc private func close() { dismiss(animated: true) }
    @objc private func create() { edit(nil) }

    private func edit(_ index: Int?) {
        let item = index.map { items[$0] } ?? Item(name: "", body: "", symbol: roles ? "person.fill" : "text.bubble")
        let editor = TemplateEditor()
        editor.item = item
        editor.title = roles ? "Роль".igpt : "Промпт".igpt
        editor.save = { [weak self] value in
            guard let self else { return }
            if let index { self.items[index] = value } else { self.items.append(value) }
            self.persist()
        }
        navigationController?.pushViewController(editor, animated: true)
    }

    private func persist() {
        Item.save(items, account: account, roles: roles)
        tableView.reloadData()
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        if roles { return "Выберите роль в инструкциях чата или аккаунта. После изменения роли выберите её повторно, чтобы обновить инструкции.".igpt }
        return "Добавляйте промпты кнопкой «+». Для вставки в чате введите / в пустое поле. Смахните строку для редактирования.".igpt
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { items.count }

    override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        let item = items[path.row]
        cell.textLabel?.text = item.name
        cell.detailTextLabel?.text = item.body
        cell.imageView?.image = UIImage(systemName: item.symbol)
        cell.accessoryType = .disclosureIndicator
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
        guard let insert else { edit(path.row); return }
        let body = items[path.row].body
        dismiss(animated: true) { insert(body) }
    }

    override func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt path: IndexPath) -> UISwipeActionsConfiguration? {
        let remove = UIContextualAction(style: .destructive, title: "Удалить".igpt) { [weak self] _, _, done in
            self?.items.remove(at: path.row)
            self?.persist()
            done(true)
        }
        let edit = UIContextualAction(style: .normal, title: "Изменить".igpt) { [weak self] _, _, done in
            done(true)
            self?.edit(path.row)
        }
        let config = UISwipeActionsConfiguration(actions: [remove, edit])
        config.performsFirstActionWithFullSwipe = false
        return config
    }
}

private final class TemplateEditor: UIViewController {
    var item: ChatInstructions.Template!
    var save: ((ChatInstructions.Template) -> Void)?
    private let name = UITextField()
    private let input = UITextView()
    private let icon = UIButton(configuration: .tinted())

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = appBackground
        name.placeholder = "Название".igpt
        name.text = item.name
        name.borderStyle = .roundedRect
        input.text = item.body
        input.font = ChatPreferences.bodyFont()
        input.backgroundColor = .secondarySystemBackground
        input.layer.cornerRadius = 12
        icon.showsMenuAsPrimaryAction = true
        icon.accessibilityLabel = "Значок".igpt
        icon.configuration?.image = UIImage(systemName: item.symbol)
        let symbols = ["person.fill", "text.bubble", "book.fill", "globe", "terminal", "brain", "pencil", "graduationcap", "paintpalette", "briefcase", "music.note", "star.fill"]
        icon.menu = UIMenu(children: symbols.map { symbol in
            UIAction(title: symbol, image: UIImage(systemName: symbol)) { [weak self] _ in
                self?.item.symbol = symbol
                self?.icon.configuration?.image = UIImage(systemName: symbol)
            }
        })
        let row = UIStackView(arrangedSubviews: [icon, name])
        row.spacing = 10
        let stack = UIStackView(arrangedSubviews: [row, bodyLabel("Текст".igpt), input])
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor, constant: -12),
            icon.widthAnchor.constraint(equalToConstant: 48)
        ])
        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .save, target: self, action: #selector(commit))
    }

    @objc private func commit() {
        item.name = (name.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        item.body = (input.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !item.name.isEmpty else { name.becomeFirstResponder(); return }
        guard !item.body.isEmpty else { input.becomeFirstResponder(); return }
        save?(item)
        navigationController?.popViewController(animated: true)
    }
}
