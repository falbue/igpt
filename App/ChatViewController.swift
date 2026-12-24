import UIKit

final class ChatViewController: UIViewController, UITableViewDataSource, UITextViewDelegate {
    private var chat: ChatRecord
    private let history: ChatHistory
    private let auth: ChatGPTAuth
    private let table = UITableView()
    private let composer = UITextView()
    private let placeholder = bodyLabel("Сообщение")
    private let status = bodyLabel()
    private let submit = UIButton(type: .system)
    private let retry = UIButton(type: .system)
    private let reloadModels = UIButton(type: .system)
    private let limits = UIButton(type: .system)
    private let modeButton = UIButton(type: .system)
    private lazy var modeRow = UIStackView(arrangedSubviews: [modeButton, UIView()])
    private var activeModel: ChatModel?
    private var catalogTask: Task<Void, Never>?
    private var generation: (id: UUID, task: Task<Void, Never>)?
    private var draftReply = ""
    private var lastRender: TimeInterval = 0
    private var didScrollInitially = false

    init(chat: ChatRecord, history: ChatHistory, auth: ChatGPTAuth) {
        self.chat = chat
        self.history = history
        self.auth = auth
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = chat.summary.title
        navigationItem.largeTitleDisplayMode = .never
        view.backgroundColor = appBackground
        table.backgroundColor = .clear
        table.separatorStyle = .none
        table.keyboardDismissMode = .interactive
        table.dataSource = self
        table.register(UITableViewCell.self, forCellReuseIdentifier: "message")
        table.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(table)

        composer.font = .preferredFont(forTextStyle: .body)
        composer.adjustsFontForContentSizeCategory = true
        composer.backgroundColor = .secondarySystemBackground
        composer.layer.cornerRadius = 12
        composer.accessibilityLabel = "Сообщение"
        composer.delegate = self
        placeholder.textColor = .secondaryLabel
        placeholder.isAccessibilityElement = false
        placeholder.isUserInteractionEnabled = false

        configure(submit, "Отправить", action: #selector(sendOrStop))
        configure(retry, "Повторить запрос", action: #selector(retryResponse))
        configure(reloadModels, "Повторить подключение", action: #selector(loadModels))
        configure(limits, "Лимиты в ChatGPT", action: #selector(openLimits))
        let modeHeight = modeButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        modeHeight.priority = .defaultHigh
        modeHeight.isActive = true
        modeButton.showsMenuAsPrimaryAction = true
        modeButton.accessibilityLabel = "Уровень рассуждения"
        modeRow.isHidden = true
        status.font = .preferredFont(forTextStyle: .footnote)
        status.textColor = .secondaryLabel

        let row = UIStackView(arrangedSubviews: [composer, submit])
        row.alignment = .bottom
        row.spacing = 8
        let panel = UIStackView(arrangedSubviews: [status, limits, reloadModels, retry, modeRow, row])
        panel.axis = .vertical
        panel.spacing = 4
        panel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(panel)
        view.addSubview(placeholder)

        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            table.topAnchor.constraint(equalTo: safe.topAnchor),
            table.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            table.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            table.bottomAnchor.constraint(equalTo: panel.topAnchor, constant: -8),
            panel.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor, constant: -8),
            panel.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 12),
            panel.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -12),
            composer.heightAnchor.constraint(equalToConstant: 70),
            submit.widthAnchor.constraint(equalToConstant: 44),
            placeholder.leadingAnchor.constraint(equalTo: composer.leadingAnchor, constant: 6),
            placeholder.trailingAnchor.constraint(equalTo: composer.trailingAnchor, constant: -6),
            placeholder.topAnchor.constraint(equalTo: composer.topAnchor, constant: 8)
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(stopOnBackground(_:)),
                                               name: UIApplication.didEnterBackgroundNotification, object: nil)
        limits.isHidden = true
        loadModels()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if !didScrollInitially {
            didScrollInitially = true
            updateMessages(follow: true)
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stopResponse()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if isViewLoaded, previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory {
            table.reloadData()
        }
    }

    @objc private func stopOnBackground(_ notification: Notification) {
        stopResponse()
    }

    private func configure(_ button: UIButton, _ label: String, action: Selector) {
        button.setTitle(label, for: .normal)
        button.titleLabel?.font = .preferredFont(forTextStyle: .body)
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        button.titleLabel?.numberOfLines = 0
        button.addTarget(self, action: action, for: .touchUpInside)
        let height = button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        height.priority = .defaultHigh
        height.isActive = true
    }

    @objc private func loadModels() {
        guard catalogTask == nil else { return }
        setStatus("Подключение к ChatGPT…")
        catalogTask = Task { [weak self] in
            guard let self else { return }
            defer {
                catalogTask = nil
                updateControls()
                updateReasoningPicker()
            }
            do {
                let credentials = try await auth.freshCredentials(for: history.clientID)
                let catalog = try await auth.models(for: credentials)
                let configurable = catalog.filter { !$0.efforts.isEmpty }
                let model = configurable.first { $0.slug == chat.model }
                    ?? configurable.first { $0.slug == "gpt-6.2-sol" }
                    ?? configurable.first
                    ?? catalog.first { $0.slug == chat.model }
                    ?? catalog.first
                activeModel = model
                chat.model = model?.slug
                if chat.reasoningEffort.map({ model?.efforts.contains($0) == true }) != true {
                    chat.reasoningEffort = model?.efforts.first
                }
                setStatus(model == nil ? "Подписка не вернула доступных моделей." : nil)
            } catch {
                show(error)
            }
        }
        updateControls()
    }

    func textViewDidChange(_ textView: UITextView) {
        updateControls()
    }

    private var typedMessage: String {
        (composer.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func updateControls() {
        let generating = generation != nil
        let available = activeModel != nil
        submit.setTitle(nil, for: .normal)
        let image = UIImage(systemName: generating ? "stop.fill" : "arrow.up.circle.fill",
                            withConfiguration: UIImage.SymbolConfiguration(textStyle: .title2))
        submit.setImage(image, for: .normal)
        submit.accessibilityLabel = generating ? "Остановить ответ" : "Отправить"
        submit.isEnabled = generating || (available && !typedMessage.isEmpty)
        retry.isHidden = generating || !available ||
            !(chat.messages.last?.role == .user || chat.messages.last?.interrupted == true)
        reloadModels.isHidden = available || catalogTask != nil
        placeholder.isHidden = !(composer.text ?? "").isEmpty
    }

    private func updateReasoningPicker() {
        guard let activeModel else {
            modeRow.isHidden = true
            return
        }
        let fastest = activeModel.efforts.first
        let options = activeModel.efforts.map { effort in
            UIAction(title: effort.title(fastest: fastest), state: effort == chat.reasoningEffort ? .on : .off) {
                [weak self] _ in
                guard let self, generation == nil else { return }
                var updated = chat
                updated.reasoningEffort = effort
                if save(updated) { updateReasoningPicker() }
            }
        }
        let title = chat.reasoningEffort?.title(fastest: fastest) ?? "По умолчанию"
        var config = UIButton.Configuration.tinted()
        config.title = title
        config.cornerStyle = .capsule
        config.image = options.count > 1 ? UIImage(systemName: "chevron.down") : nil
        config.imagePlacement = .trailing
        config.imagePadding = 6
        modeButton.configuration = config
        modeButton.menu = UIMenu(title: "Уровень рассуждения", children: options)
        modeButton.accessibilityValue = title
        modeButton.isEnabled = generation == nil && options.count > 1
        modeRow.isHidden = false
    }

    @objc private func sendOrStop() {
        if generation != nil {
            stopResponse()
            return
        }
        let text = typedMessage
        guard !text.isEmpty, let model = activeModel else { return }
        var updated = chat
        updated.add(ChatMessage(role: .user, text: text))
        guard save(updated) else { return }
        composer.text = ""
        composer.resignFirstResponder()
        startResponse(model: model.slug)
    }

    @objc private func retryResponse() {
        guard generation == nil, let model = activeModel else { return }
        startResponse(model: model.slug)
    }

    @objc private func openLimits() {
        UIApplication.shared.open(URL(string: "https://chatgpt.com/settings/usage")!)
    }

    private func startResponse(model: String) {
        let messages = chat.messages
        let effort = chat.reasoningEffort
        setStatus("Ожидание ответа…")
        draftReply = ""
        lastRender = 0
        let id = UUID()
        let task = Task { [weak self] in
            guard let self else { return }
            do {
                let text = try await auth.stream(model: model, effort: effort, messages: messages, clientID: history.clientID) {
                    [weak self] delta in
                    if self?.generation?.id == id { self?.receive(delta) }
                }
                guard generation?.id == id else { return }
                draftReply = text
                setStatus(nil)
                finishResponse(completed: true)
            } catch {
                guard generation?.id == id else { return }
                show(error)
                finishResponse(completed: false)
            }
        }
        generation = (id, task)
        updateControls()
        updateReasoningPicker()
        updateMessages(follow: true)
    }

    private func stopResponse() {
        guard let generation else { return }
        generation.task.cancel()
        setStatus("Ответ остановлен.")
        finishResponse(completed: false)
    }

    private func finishResponse(completed: Bool) {
        let follow = nearBottom
        if !draftReply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            var updated = chat
            updated.add(ChatMessage(role: .assistant, text: draftReply, interrupted: !completed))
            if !save(updated) { chat = updated }
        }
        draftReply = ""
        generation = nil
        updateControls()
        updateReasoningPicker()
        updateMessages(follow: follow)
    }

    private func receive(_ delta: String) {
        draftReply.append(delta)
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastRender >= 0.08 else { return }
        let follow = nearBottom
        lastRender = now
        if status.text != nil { setStatus(nil) }
        updateMessages(follow: follow)
    }

    private func save(_ updated: ChatRecord) -> Bool {
        do {
            try history.save(updated)
            chat = updated
            title = chat.summary.title
            return true
        } catch {
            setStatus("Не удалось сохранить изменения чата.")
            return false
        }
    }

    private func show(_ error: Error) {
        let message = (error as? LocalizedError)?.errorDescription ?? "Не удалось выполнить запрос."
        setStatus(message)
        let issue = (error as? ChatServiceFailure)?.issue ?? error
        if (issue as? ChatResponseIssue) == .usageLimit { limits.isHidden = false }
    }

    private func setStatus(_ text: String?) {
        status.text = text
        status.isHidden = text == nil
        limits.isHidden = true
    }

    private var nearBottom: Bool {
        table.contentSize.height - (table.contentOffset.y + table.bounds.height) < 100
    }

    private func updateMessages(follow: Bool) {
        table.reloadData()
        let count = chat.messages.count + (draftReply.isEmpty ? 0 : 1)
        if follow, count > 0, view.window != nil {
            table.layoutIfNeeded()
            table.scrollToRow(at: IndexPath(row: count - 1, section: 0), at: .bottom, animated: false)
        }
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        chat.messages.count + (draftReply.isEmpty ? 0 : 1)
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "message", for: indexPath)
        let isDraft = indexPath.row == chat.messages.count
        let message = isDraft ? ChatMessage(role: .assistant, text: draftReply) : chat.messages[indexPath.row]
        var content = cell.defaultContentConfiguration()
        content.text = message.role == .user ? "Вы" : (message.interrupted ? "ChatGPT · прервано" : "ChatGPT")
        content.textProperties.font = .preferredFont(forTextStyle: .caption1)
        content.textProperties.color = .secondaryLabel
        content.secondaryTextProperties.font = .preferredFont(forTextStyle: .body)
        content.secondaryTextProperties.color = .label
        content.secondaryTextProperties.numberOfLines = 0
        if message.role == .assistant && !isDraft {
            content.secondaryAttributedText = chatMarkdown(message.text)
        } else {
            content.secondaryText = message.text
        }
        cell.contentConfiguration = content
        cell.selectionStyle = .none
        cell.backgroundColor = message.role == .user ? .secondarySystemBackground : .clear
        return cell
    }
}
