import Network
import PhotosUI
import UniformTypeIdentifiers
import UIKit

final class ChatViewController: UIViewController, UITableViewDataSource, UITableViewDelegate, UITextViewDelegate,
                                PHPickerViewControllerDelegate, UIDocumentPickerDelegate {
    private let session: ChatSession
    private let customTitle: String?
    var isTemporary: Bool { history.temporary }
    private var chatTitle: String { history.temporary ? "Временный чат".igpt : (customTitle ?? chat.summary.title) }
    private var chat: ChatRecord {
        get { session.chat }
        set { session.chat = newValue }
    }
    private var history: ChatHistory { session.history }
    private let earlierButton = UIButton(type: .system)
    private let estimate = bodyLabel()
    private var historyEstimate: ChatEstimate?
    private var estimateTask: Task<Void, Never>?
    private var paging = false
    private let jump = UIButton(type: .system)
    private var draftSave: Task<Void, Never>?
    private var draftDirty = false
    private var lastSave: TimeInterval = 0
    private var connectivity: NWPathMonitor?
    private var lostNetwork = false
    deinit { connectivity?.cancel() }
    private let auth: ChatGPTAuth
    private let table = UITableView()
    private let composer = UITextView()
    private let placeholder = bodyLabel("Сообщение".igpt)
    private let status = bodyLabel()
    private let speech = ChatSpeech()
    private let stopReading = UIButton(type: .system)
    private var recognizePhoto = false
    var scanOnOpen = false
    private let submit = UIButton(type: .system)
    private let resumeButton = UIButton(type: .system)
    private let retry = UIButton(type: .system)
    private let reloadModels = UIButton(type: .system)
    private let limits = UIButton(type: .system)
    private lazy var instructionsButton = UIBarButtonItem(image: UIImage(systemName: "person.text.rectangle"),
                                                           style: .plain, target: self, action: #selector(editInstructions))
    private let modelButton = UIBarButtonItem(image: UIImage(systemName: "slider.horizontal.3"), style: .plain,
                                             target: nil, action: nil)
    private let attachmentButton = UIButton(type: .system)
    private let attachmentList = UIStackView()
    private var photoTools: [UIButton] = []
    private var attachmentImport = false
    private var attachments: [ChatAttachment] {
        get { session.draft.attachments }
        set { session.draft.attachments = newValue }
    }
    private var models: [ChatModel] = []
    private var activeModel: ChatModel?
    private var catalogTask: Task<Void, Never>?
    private var displayedDraft = ""
    private var lastRender: TimeInterval = 0
    private var pendingRender: Task<Void, Never>?
    private var didScrollInitially = false

    init(session: ChatSession, auth: ChatGPTAuth, customTitle: String?) {
        self.customTitle = customTitle
        self.session = session
        self.auth = auth
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = chatTitle
        if let index = try? history.library(), let folder = index[chat.summary.id].folder, index.projects?[folder] != nil {
            navigationItem.prompt = "▣ " + folder
        }
        navigationItem.largeTitleDisplayMode = .never
        modelButton.accessibilityLabel = "Модель чата".igpt
        instructionsButton.accessibilityLabel = "Роль и инструкции чата".igpt
        let more = UIBarButtonItem(image: UIImage(systemName: "ellipsis.circle"), menu: UIMenu(children: [
            UIAction(title: "Найти в чате".igpt, image: UIImage(systemName: "magnifyingglass")) { [weak self] _ in self?.showIndex(0) },
            UIAction(title: "Закладки".igpt, image: UIImage(systemName: "bookmark")) { [weak self] _ in self?.showIndex(1) },
            UIAction(title: "Галерея и файлы".igpt, image: UIImage(systemName: "photo.on.rectangle")) { [weak self] _ in self?.showIndex(2) },
            UIAction(title: "Промпты".igpt, image: UIImage(systemName: "text.bubble")) { [weak self] _ in self?.prompts() }
        ]))
        more.accessibilityLabel = "Меню чата".igpt
        navigationItem.rightBarButtonItems = [more, modelButton, instructionsButton]
        view.backgroundColor = appBackground
        table.backgroundColor = .clear
        table.separatorStyle = .none
        table.keyboardDismissMode = .interactive
        table.dataSource = self
        table.delegate = self
        table.register(ChatMessageCell.self, forCellReuseIdentifier: "message")
        table.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(table)
        earlierButton.addTarget(self, action: #selector(loadEarlier), for: .touchUpInside)
        updateHeader()
        estimate.font = .preferredFont(forTextStyle: .caption1)
        estimate.textColor = .secondaryLabel
        estimate.textAlignment = .center
        estimate.isHidden = true
        NotificationCenter.default.addObserver(self, selector: #selector(thermalChanged),
                                               name: ProcessInfo.thermalStateDidChangeNotification, object: nil)

        composer.font = ChatPreferences.bodyFont()
        composer.adjustsFontForContentSizeCategory = true
        composer.backgroundColor = .secondarySystemBackground
        composer.layer.cornerRadius = 16
        composer.layer.cornerCurve = .continuous
        composer.textContainerInset = UIEdgeInsets(top: 10, left: 8, bottom: 10, right: 8)
        composer.accessibilityLabel = "Сообщение".igpt
        composer.delegate = self
        if history.temporary { placeholder.text = "Без сохранения истории".igpt }
        placeholder.textColor = .secondaryLabel
        placeholder.isAccessibilityElement = false
        placeholder.isUserInteractionEnabled = false

        configure(stopReading, "Остановить чтение".igpt, action: #selector(stopSpeech))
        stopReading.isHidden = true
        speech.onChange = { [weak self] reading in self?.stopReading.isHidden = !reading }
        NotificationCenter.default.addObserver(speech, selector: #selector(ChatSpeech.stop),
                                               name: UIApplication.didEnterBackgroundNotification, object: nil)
        configure(submit, "Отправить".igpt, action: #selector(sendOrStop))
        configure(resumeButton, "Продолжить ответ".igpt, action: #selector(continueResponse))
        configure(retry, "Повторить запрос".igpt, action: #selector(retryResponse))
        configure(reloadModels, "Повторить подключение".igpt, action: #selector(loadModels))
        configure(limits, "Лимиты в ChatGPT".igpt, action: #selector(openLimits))
        status.font = .preferredFont(forTextStyle: .footnote)
        status.textColor = .secondaryLabel

        attachmentButton.setImage(UIImage(systemName: "paperclip"), for: .normal)
        attachmentButton.accessibilityLabel = "Прикрепить".igpt
        attachmentButton.showsMenuAsPrimaryAction = true
        attachmentButton.menu = UIMenu(children: [
            UIAction(title: "Фото".igpt, image: UIImage(systemName: "photo")) { [weak self] _ in self?.pickPhoto() },
            UIAction(title: "Текст с фото".igpt, image: UIImage(systemName: "text.viewfinder")) { [weak self] _ in
                self?.pickPhoto(recognize: true)
            },
            UIAction(title: "Файл".igpt, image: UIImage(systemName: "doc")) { [weak self] _ in self?.pickFile() }
        ])
        attachmentList.axis = .vertical
        attachmentList.spacing = 2
        attachmentList.isHidden = true

        let row = UIStackView(arrangedSubviews: [attachmentButton])
        for (index, symbol) in ChatToolSettings.symbols.enumerated() where ChatToolSettings.visible(index) {
            let tool = UIButton(type: .system, primaryAction: UIAction { [weak self] _ in
                switch index {
                case 0: self?.prompts()
                case 1: self?.pickPhoto()
                default: self?.pickPhoto(recognize: true)
                }
            })
            tool.setImage(UIImage(systemName: symbol), for: .normal)
            tool.accessibilityLabel = ChatToolSettings.names[index]
            tool.widthAnchor.constraint(equalToConstant: 36).isActive = true
            tool.heightAnchor.constraint(equalToConstant: 44).isActive = true
            if index != 0 { photoTools.append(tool) }
            row.addArrangedSubview(tool)
        }
        row.addArrangedSubview(composer)
        row.addArrangedSubview(submit)
        row.alignment = .bottom
        row.spacing = 8
        let panel = UIStackView(arrangedSubviews: [status, stopReading, limits, reloadModels, retry, resumeButton, attachmentList, estimate, row])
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
            attachmentButton.widthAnchor.constraint(equalToConstant: 44),
            attachmentButton.heightAnchor.constraint(equalToConstant: 44),
            submit.heightAnchor.constraint(equalToConstant: 44),
            placeholder.leadingAnchor.constraint(equalTo: composer.leadingAnchor, constant: 13),
            placeholder.trailingAnchor.constraint(equalTo: composer.trailingAnchor, constant: -13),
            placeholder.topAnchor.constraint(equalTo: composer.topAnchor, constant: 10)
        ])
        jump.configuration = .filled()
        jump.configuration?.cornerStyle = .capsule
        jump.configuration?.image = UIImage(systemName: "arrow.down")
        jump.accessibilityLabel = "К последнему сообщению".igpt
        jump.translatesAutoresizingMaskIntoConstraints = false
        jump.isHidden = true
        jump.addTarget(self, action: #selector(scrollToLast), for: .touchUpInside)
        view.addSubview(jump)
        NSLayoutConstraint.activate([
            jump.trailingAnchor.constraint(equalTo: table.trailingAnchor, constant: -12),
            jump.bottomAnchor.constraint(equalTo: table.bottomAnchor, constant: -8),
            jump.widthAnchor.constraint(equalToConstant: 44),
            jump.heightAnchor.constraint(equalToConstant: 44)
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(saveDraft),
                                               name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(returnedToApp),
                                               name: UIApplication.didBecomeActiveNotification, object: nil)
        composer.text = session.draft.text
        refreshAttachmentList()
        displayedDraft = session.partial
        session.isVisible = { [weak self] in self?.viewIfLoaded?.window != nil }
        session.onDelta = { [weak self] in self?.receive() }
        session.onFinish = { [weak self] error, stopped in self?.finishResponse(error, stopped: stopped) }
        limits.isHidden = true
        loadModels()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if scanOnOpen {
            scanOnOpen = false
            pickPhoto(recognize: true)
        }
        scheduleEstimate()
        if displayedDraft != session.partial {
            displayedDraft = session.partial
            updateMessages(follow: !didScrollInitially || (nearBottom && ChatPreferences.followsResponse))
            didScrollInitially = true
        } else if !didScrollInitially {
            didScrollInitially = true
            updateMessages(follow: true)
        }
    }

    override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        if parent == nil, history.temporary { session.stop() }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        speech.stop()
        estimateTask?.cancel()
        saveDraft()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if isViewLoaded, previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory {
            composer.font = ChatPreferences.bodyFont()
            table.reloadData()
        }
    }

    @objc private func saveDraft() {
        draftSave?.cancel()
        guard draftDirty else { return }
        do {
            try history.saveDraft(session.draft, for: chat.summary.id)
            draftDirty = false
            lastSave = ProcessInfo.processInfo.systemUptime
        } catch { setStatus("Не удалось сохранить черновик.".igpt) }
    }

    private func draftChanged() {
        session.draft.text = composer.text ?? ""
        draftDirty = true
        draftSave?.cancel()
        if ProcessInfo.processInfo.systemUptime - lastSave > 2 {
            saveDraft()
            return
        }
        draftSave = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 300_000_000) } catch { return }
            self?.saveDraft()
        }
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
        connectivity?.cancel()
        connectivity = nil
        setStatus("Подключение к ChatGPT…".igpt)
        catalogTask = Task { [weak self] in
            guard let self else { return }
            defer {
                catalogTask = nil
                updateControls()
            }
            do {
                let credentials = try await auth.freshCredentials(for: history.clientID)
                let catalog = try await auth.models(for: credentials)
                models = ChatModel.choices(catalog)
                let preferred = ChatPreferences.preferredModel(for: history.clientID)
                let configurable = catalog.filter { !$0.efforts.isEmpty }
                let model = models.first { $0.selectionID == chat.model }
                    ?? models.first { $0.selectionID == preferred }
                    ?? configurable.first { $0.slug == "gpt-6.2-sol" }
                    ?? configurable.first
                    ?? catalog.first
                activeModel = model
                updateModelMenu()
                chat.model = model?.selectionID
                setStatus(model == nil ? "Подписка не вернула доступных моделей.".igpt : nil)
            } catch {
                show(error)
            }
        }
        updateControls()
    }

    func textViewDidChange(_ textView: UITextView) {
        if textView.text == "/" && textView.markedTextRange == nil { prompts(slash: true) }
        draftChanged()
        updateControls()
    }

    private var typedMessage: String {
        (composer.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func updateControls() {
        scheduleEstimate()
        let generating = session.generating
        let available = activeModel != nil
        submit.setTitle(nil, for: .normal)
        let image = UIImage(systemName: generating ? "stop.fill" : "arrow.up.circle.fill",
                            withConfiguration: UIImage.SymbolConfiguration(textStyle: .title2))
        submit.setImage(image, for: .normal)
        submit.accessibilityLabel = generating ? "Остановить ответ".igpt : "Отправить".igpt
        submit.isEnabled = generating || (available && !attachmentImport && (!typedMessage.isEmpty || !attachments.isEmpty))
        attachmentButton.isEnabled = !generating && !attachmentImport && attachments.count < ChatAttachment.maxPerMessage
        for tool in photoTools { tool.isEnabled = attachmentButton.isEnabled }
        resumeButton.isHidden = generating || !available || chat.messages.last?.interrupted != true
        resumeButton.isEnabled = !attachmentImport
        instructionsButton.isEnabled = !generating
        modelButton.isEnabled = !generating && !models.isEmpty
        retry.isHidden = generating || !available || !canRetry
        reloadModels.isHidden = available || catalogTask != nil
        placeholder.isHidden = !(composer.text ?? "").isEmpty
    }

    @objc private func editInstructions() {
        guard !session.generating else { return }
        let editor = ChatInstructionsController(account: history.clientID, local: true, settings: chat.instructions ?? ChatInstructions()) {
            [weak self] value in
            guard let self, !self.session.generating else { return false }
            var updated = self.chat
            updated.instructions = value == ChatInstructions() ? nil : value
            return self.save(updated)
        }
        let navigation = UINavigationController(rootViewController: editor)
        navigation.modalPresentationStyle = .fullScreen
        present(navigation, animated: !UIAccessibility.isReduceMotionEnabled)
    }

    private func updateModelMenu() {
        let title = activeModel?.title ?? "Модель чата".igpt
        modelButton.accessibilityValue = activeModel?.title
        modelButton.menu = UIMenu(title: title, children: models.map { model in
            UIAction(title: model.title, state: model.selectionID == activeModel?.selectionID ? .on : .off) { [weak self] _ in
                guard let self, !self.session.generating else { return }
                var updated = self.chat
                updated.model = model.selectionID
                guard self.save(updated) else { return }
                self.activeModel = model
                self.updateModelMenu()
                self.updateControls()
            }
        })
    }

    @objc private func stopSpeech() { speech.stop() }

    private func pickPhoto(recognize: Bool = false) {
        recognizePhoto = recognize
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = 1
        config.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = self
        present(picker, animated: !UIAccessibility.isReduceMotionEnabled)
    }

    private func pickFile() {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.pdf, .text, .json, .image], asCopy: false)
        picker.delegate = self
        present(picker, animated: !UIAccessibility.isReduceMotionEnabled)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: !UIAccessibility.isReduceMotionEnabled)
        guard let provider = results.first?.itemProvider,
              let type = provider.registeredTypeIdentifiers.first(where: { UTType($0)?.conforms(to: .image) == true }) else { return }
        attachmentImport = true
        updateControls()
        let scan = recognizePhoto
        if scan { setStatus("Распознавание текста…".igpt) }
        let name = provider.suggestedName
        provider.loadFileRepresentation(forTypeIdentifier: type) { [weak self] url, error in
            let result = Result {
                guard let url else { throw error ?? CocoaError(.fileReadUnknown) }
                return try ChatAttachment.importing(url, name: name, isPhoto: true)
            }
            if scan {
                let text = result.flatMap { photo in Result { try PhotoText.recognize(photo) } }
                Task { @MainActor in self?.completeScan(text) }
            } else {
                Task { @MainActor in self?.completeImport(result) }
            }
        }
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        attachmentImport = true
        updateControls()
        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                Result { try ChatAttachment.importing(url) }
            }.value
            self?.completeImport(result)
        }
    }

    private func completeScan(_ result: Result<String, Error>) {
        attachmentImport = false
        defer { updateControls() }
        switch result {
        case .success(let text) where !text.isEmpty:
            composer.text = [composer.text ?? "", text].filter { !$0.isEmpty }.joined(separator: "\n")
            draftChanged()
            saveDraft()
            setStatus(nil)
        case .success: setStatus("На фото не найден текст.".igpt)
        case .failure: setStatus("Не удалось распознать текст на фото.".igpt)
        }
    }

    private func completeImport(_ result: Result<ChatAttachment, Error>) {
        attachmentImport = false
        defer { updateControls() }
        switch result {
        case let .success(attachment):
            let existing = chat.messages.flatMap(\.supportedAttachments) + attachments
            let prefixBytes = chat.earlier?.reduce(0) { $0 + $1.attachmentBytes } ?? 0
            let total = existing.reduce(attachment.data.count + prefixBytes) { $0 + $1.data.count }
            guard attachments.count < ChatAttachment.maxPerMessage, total <= ChatAttachment.maxConversationBytes else {
                setStatus("Достигнут лимит вложений. Удалите вложение из черновика или создайте новый чат.".igpt)
                return
            }
            attachments.append(attachment)
            draftChanged()
            saveDraft()
            setStatus(nil)
            refreshAttachmentList()
        case let .failure(error):
            show(error)
        }
    }

    private func refreshAttachmentList() {
        for row in attachmentList.arrangedSubviews { row.removeFromSuperview() }
        attachmentList.isHidden = attachments.isEmpty
        for (index, attachment) in attachments.enumerated() {
            let label = bodyLabel(attachment.name)
            label.font = .preferredFont(forTextStyle: .footnote)
            label.numberOfLines = 1
            label.lineBreakMode = .byTruncatingMiddle
            let remove = UIButton(type: .system, primaryAction: UIAction { [weak self] _ in
                guard let self, self.attachments.indices.contains(index) else { return }
                self.attachments.remove(at: index)
                self.draftChanged()
                self.saveDraft()
                self.refreshAttachmentList()
                self.updateControls()
            })
            remove.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
            remove.accessibilityLabel = String(format: "Удалить %@".igpt, String(describing: attachment.name))
            remove.widthAnchor.constraint(equalToConstant: 44).isActive = true
            remove.heightAnchor.constraint(equalToConstant: 44).isActive = true
            let row = UIStackView(arrangedSubviews: [label, remove])
            if attachment.kind == .image {
                row.insertArrangedSubview(ChatPhoto(attachment, compact: true), at: 0)
                row.spacing = 8
            }
            row.alignment = .center
            attachmentList.addArrangedSubview(row)
        }
    }

    @objc private func sendOrStop() {
        if session.generating {
            ChatPreferences.feedback()
            session.stop()
            return
        }
        let text = typedMessage
        guard (!text.isEmpty || !attachments.isEmpty), !attachmentImport, let model = activeModel else { return }
        let previous = chat
        var updated = chat
        updated.add(ChatMessage(role: .user, text: text, attachments: attachments.isEmpty ? nil : attachments))
        guard save(updated) else { return }
        let rollback = attachments.isEmpty ? nil : previous
        composer.text = ""
        attachments.removeAll()
        draftChanged()
        saveDraft()
        refreshAttachmentList()
        composer.resignFirstResponder()
        startResponse(model: model, previous: rollback)
    }

    private var canRetry: Bool {
        guard let last = chat.messages.last else { return false }
        if last.role == .assistant { return last.interrupted }
        return !last.text.isEmpty || !last.supportedAttachments.isEmpty
    }

    @objc private func retryResponse() {
        guard canRetry, !session.generating, let model = activeModel else { return }
        let index = chat.messages.last?.role == .assistant ? chat.messages.count - 1 : nil
        startResponse(model: model, replacing: index)
    }

    @objc private func openLimits() {
        UIApplication.shared.open(URL(string: "https://chatgpt.com/settings/usage")!)
    }

    private func startResponse(model: ChatModel, replacing index: Int? = nil, previous: ChatRecord? = nil) {
        ChatPreferences.feedback()
        setStatus("Ожидание ответа…".igpt)
        displayedDraft = ""
        lastRender = 0
        connectivity?.cancel()
        connectivity = nil
        session.start(model, replacing: index, previous: previous)
        updateControls()
        updateMessages(follow: true)
    }

    private func finishResponse(_ error: Error?, stopped: Bool) {
        historyEstimate = nil
        pendingRender?.cancel()
        pendingRender = nil
        let follow = nearBottom
        displayedDraft = ""
        title = chatTitle
        if let error {
            composer.text = session.draft.text
            refreshAttachmentList()
            show(error)
        } else {
            setStatus(stopped ? "Ответ остановлен.".igpt : nil)
        }
        updateControls()
        updateMessages(follow: follow && ChatPreferences.followsResponse)
    }

    @objc private func returnedToApp() {
        if session.generating { receive() }
    }

    private func receive() {
        guard pendingRender == nil else { return }
        guard viewIfLoaded?.window != nil, UIApplication.shared.applicationState == .active else { return }
        let slow = ProcessInfo.processInfo.isLowPowerModeEnabled || displayedDraft.utf8.count > 4000
            || ProcessInfo.processInfo.thermalState == .fair
        let interval = (ChatPreferences.hot || displayedDraft.utf8.count > 16000) ? 1.0 : (slow ? 0.5 : 0.25)
        let delay = interval - (ProcessInfo.processInfo.systemUptime - lastRender)
        if delay <= 0 {
            renderDraft()
        } else {
            pendingRender = Task { [weak self] in
                do {
                    try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                } catch {
                    return
                }
                guard let self else { return }
                self.pendingRender = nil
                self.renderDraft()
            }
        }
    }

    private func renderDraft() {
        let follow = nearBottom
        lastRender = ProcessInfo.processInfo.systemUptime
        if status.text != nil { setStatus(nil) }
        guard displayedDraft != session.partial else { return }
        let inserting = displayedDraft.isEmpty
        displayedDraft = session.partial
        let index = IndexPath(row: chat.messages.count, section: 0)
        UIView.performWithoutAnimation {
            if inserting {
                table.insertRows(at: [index], with: .none)
            } else if let cell = table.cellForRow(at: index) as? ChatMessageCell {
                cell.configure(ChatMessage(role: .assistant, text: displayedDraft))
                table.beginUpdates()
                table.endUpdates()
            }
            if follow, ChatPreferences.followsResponse, view.window != nil {
                table.scrollToRow(at: index, at: .bottom, animated: false)
            }
        }
    }

    private func save(_ updated: ChatRecord) -> Bool {
        do {
            try history.save(updated)
            historyEstimate = nil
            chat = updated
            title = chatTitle
            return true
        } catch {
            setStatus("Не удалось сохранить изменения чата.".igpt)
            return false
        }
    }

    private func show(_ error: Error) {
        Diagnostics.record(error)
        if let issue = error as? AuthIssue, case .network = issue {
            connectivity?.cancel()
            let monitor = NWPathMonitor()
            connectivity = monitor
            lostNetwork = false
            monitor.pathUpdateHandler = { [weak self, weak monitor] path in
                DispatchQueue.main.async {
                    guard let self, let monitor, self.connectivity === monitor else { return }
                    guard path.status == .satisfied else { self.lostNetwork = true; return }
                    monitor.cancel()
                    self.connectivity = nil
                    if self.activeModel == nil && self.lostNetwork {
                        self.loadModels()
                    } else if self.activeModel == nil {
                        self.setStatus("Сеть доступна. Повторите подключение.".igpt)
                    } else if !self.session.generating {
                        self.setStatus("Сеть доступна. Можно повторить запрос.".igpt)
                    }
                }
            }
            monitor.start(queue: DispatchQueue(label: "igpt.reconnect"))
        }
        let message = (error as? LocalizedError)?.errorDescription ?? "Не удалось выполнить запрос.".igpt
        setStatus(message)
        let issue = (error as? ChatServiceFailure)?.issue ?? error
        if (issue as? ChatResponseIssue) == .usageLimit { limits.isHidden = false }
    }

    private func setStatus(_ text: String?) {
        status.text = text
        status.isHidden = text == nil
        limits.isHidden = true
    }

    private func selectVersion(_ number: Int, at index: Int) {
        guard !session.generating, chat.messages.indices.contains(index) else { return }
        var updated = chat
        updated.select(number, at: index)
        ChatPreferences.feedback()
        guard save(updated) else { return }
        setStatus(nil)
        updateControls()
        updateMessages(follow: false)
        table.scrollToRow(at: IndexPath(row: index, section: 0), at: .top, animated: false)
    }

    private func changeMessage(at index: Int) {
        guard !session.generating, chat.messages.indices.contains(index) else { return }
        guard let model = activeModel else {
            setStatus("Для нового ответа подключитесь к ChatGPT.".igpt)
            return
        }
        let message = chat.messages[index]
        if message.role == .assistant {
            guard index > 0, chat.messages[index - 1].role == .user else { return }
            startResponse(model: model, replacing: index)
        } else {
            let editor = ChatEditController(message: message) { [weak self] text in
                guard let self, !self.session.generating else { return }
                var updated = self.chat
                updated.fork(at: index, replacingWith: ChatMessage(role: .user, text: text))
                if self.save(updated) { self.startResponse(model: model) }
            }
            present(UINavigationController(rootViewController: editor), animated: !UIAccessibility.isReduceMotionEnabled)
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        jump.isHidden = nearBottom
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        jump.isHidden = nearBottom
    }

    @objc private func scrollToLast() {
        let count = table.numberOfRows(inSection: 0)
        guard count > 0 else { return }
        table.scrollToRow(at: IndexPath(row: count - 1, section: 0), at: .bottom,
                          animated: !UIAccessibility.isReduceMotionEnabled)
    }

    private var nearBottom: Bool {
        table.contentSize.height - (table.contentOffset.y + table.bounds.height) < 100
    }

    private func updateMessages(follow: Bool) {
        updateHeader()
        table.reloadData()
        let count = chat.messages.count + (displayedDraft.isEmpty ? 0 : 1)
        if count == 0 && !session.generating {
            table.backgroundView = StartView(title: isTemporary ? "Временный чат".igpt : "Чем помочь?".igpt,
                detail: isTemporary ? "Диалог исчезнет при выходе.".igpt : "Введите / для выбора промпта или начните с вопроса.".igpt,
                button: "Выбрать промпт".igpt) { [weak self] in self?.prompts() }
        } else { table.backgroundView = nil }
        if follow, count > 0, view.window != nil {
            table.layoutIfNeeded()
            table.scrollToRow(at: IndexPath(row: count - 1, section: 0), at: .bottom, animated: false)
        }
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        chat.messages.count + (displayedDraft.isEmpty ? 0 : 1)
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "message", for: indexPath) as! ChatMessageCell
        let isDraft = indexPath.row == chat.messages.count
        let message = isDraft ? ChatMessage(role: .assistant, text: displayedDraft) : chat.messages[indexPath.row]
        cell.configure(message)
        let index = indexPath.row
        let action: (() -> Void)? = isDraft ? nil : { [weak self] in self?.changeMessage(at: index) }
        let speak: (() -> Void)? = message.role == .assistant && !isDraft ? { [weak self] in
            self?.speech.read(message.text)
        } : nil
        cell.configureActions(menu: isDraft ? nil : messageMenu(index), marked: message.bookmarked == true, speak: speak, versions: chat.choices(at: index), enabled: !session.generating,
                              select: { [weak self] in self?.selectVersion($0, at: index) }, perform: action)
        return cell
    }
}

private extension ChatViewController {
    @objc func thermalChanged() {
        if ChatPreferences.hot { ChatSVGPreview.clearCache() }
        scheduleEstimate()
    }

    func scheduleEstimate() {
        estimateTask?.cancel()
        let hot = ChatPreferences.hot
        let text = typedMessage
        let files = attachments
        guard !session.generating, !text.isEmpty || !files.isEmpty else {
            estimate.text = hot ? "Экономия при нагреве".igpt : nil
            estimate.isHidden = !hot
            return
        }
        let context = ChatContext.current
        let snapshot = chat
        let account = history.clientID
        estimateTask = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: hot ? 700_000_000 : 300_000_000)
                let draft = ChatMessage(role: .user, text: text, attachments: files)
                if self?.historyEstimate == nil {
                    let instructions = ChatInstructions.general(for: account).resolved(with: snapshot.instructions)
                    let request = try await self?.history.prepare(context, chat: snapshot, model: "", effort: nil,
                                                            instructions: instructions, draft: draft)
                    try Task.checkCancellation()
                    guard let request else { return }
                    self?.historyEstimate = ChatEstimate(request, excludingDraft: true, draftFiles: files.count)
                }
                guard let base = self?.historyEstimate else { return }
                let result = ChatEstimate(history: base, draft: draft)
                let media = result.hasMedia ? " · фото/PDF условно".igpt : ""
                let mode = hot ? " · экономия при нагреве".igpt : ""
                self?.estimate.text = String(format: "≈ %@ токенов на входе".igpt, String(describing: result.tokens.formatted())) + media + mode
                self?.estimate.isHidden = false
            } catch {
                if !Task.isCancelled { self?.estimate.isHidden = true }
            }
        }
    }

    func updateHeader() {
        guard chat.earlier?.isEmpty == false else {
            table.tableHeaderView = nil
            return
        }
        earlierButton.frame = CGRect(x: 0, y: 0, width: table.bounds.width, height: 48)
        earlierButton.setTitle(paging ? "Загрузка…".igpt : "Загрузить предыдущие сообщения".igpt, for: .normal)
        earlierButton.isEnabled = !paging
        if table.tableHeaderView == nil { table.tableHeaderView = earlierButton }
    }

    @objc func loadEarlier() {
        guard !paging, let page = chat.earlier?.last else { return }
        paging = true
        updateHeader()
        Task { [weak self] in
            do {
                let older = try await Task.detached(priority: .userInitiated) { try page.decode() }.value
                guard let self else { return }
                self.paging = false
                guard self.chat.earlier?.last?.json == page.json else { self.updateHeader(); return }
                let index = IndexPath(row: 0, section: 0)
                let inset = self.table.rectForRow(at: index).minY - self.table.contentOffset.y
                self.session.prepend(older)
                self.updateMessages(follow: false)
                self.table.layoutIfNeeded()
                let anchor = IndexPath(row: older.count, section: 0)
                self.table.scrollToRow(at: anchor, at: .top, animated: false)
                self.table.contentOffset.y -= inset
            } catch {
                self?.paging = false
                self?.updateHeader()
                self?.setStatus("Не удалось загрузить предыдущие сообщения.".igpt)
            }
        }
    }
}

extension ChatViewController {
    func quote(_ text: String) {
        composer.text = ChatMessage.quotation(text) + (composer.text ?? "")
        composer.selectedRange = NSRange(location: (composer.text as NSString).length, length: 0)
        draftChanged()
        updateControls()
        composer.becomeFirstResponder()
    }

    private func prompts(slash: Bool = false) {
        let picker = TemplateList(account: history.clientID, roles: false)
        picker.insert = { [weak self] value in
            guard let self else { return }
            if slash && self.composer.text == "/" { self.composer.text = "" }
            let range = self.composer.selectedRange
            let text = (self.composer.text ?? "") as NSString
            if range.location != NSNotFound && NSMaxRange(range) <= text.length {
                self.composer.text = text.replacingCharacters(in: range, with: value)
                self.composer.selectedRange = NSRange(location: range.location + value.utf16.count, length: 0)
            } else {
                self.composer.text = (self.composer.text ?? "") + value
            }
            self.draftChanged()
            self.updateControls()
            self.composer.becomeFirstResponder()
        }
        present(UINavigationController(rootViewController: picker), animated: true)
    }

    @objc private func continueResponse() {
        guard !session.generating, let model = activeModel, let next = chat.messages.last?.continuation else { return }
        var copy = chat
        copy.add(next)
        if save(copy) { startResponse(model: model) }
    }

    func tableView(_ tableView: UITableView, leadingSwipeActionsConfigurationForRowAt path: IndexPath) -> UISwipeActionsConfiguration? {
        guard chat.messages.indices.contains(path.row) else { return nil }
        let text = chat.messages[path.row].text
        guard !text.isEmpty else { return nil }
        let reply = UIContextualAction(style: .normal, title: "Ответить".igpt) { [weak self] _, _, done in
            done(true)
            self?.quote(text)
        }
        reply.image = UIImage(systemName: "arrowshape.turn.up.left")
        reply.backgroundColor = view.tintColor
        return UISwipeActionsConfiguration(actions: [reply])
    }

    private func messageMenu(_ index: Int) -> UIMenu {
        let message = chat.messages[index]
        let marked = message.bookmarked == true
        let mark = UIAction(title: marked ? "Убрать закладку".igpt : "В закладки".igpt, image: UIImage(systemName: "bookmark"),
                            attributes: session.generating ? .disabled : []) { [weak self] _ in
            guard let self, !self.session.generating, !self.paging, self.chat.messages.indices.contains(index),
                  self.chat.messages[index].text == message.text else { return }
            var copy = self.chat
            copy.messages[index].bookmarked = marked ? nil : true
            if self.save(copy) { self.updateMessages(follow: false) }
        }
        let branch = UIAction(title: isTemporary ? "Новый временный чат отсюда".igpt : "Новый чат отсюда".igpt,
                              image: UIImage(systemName: "arrow.triangle.branch")) { [weak self] _ in
            guard let self, self.chat.messages.indices.contains(index), self.chat.messages[index].text == message.text else { return }
            let snapshot = self.chat
            Task { [weak self] in
                do {
                    let copy = try await Task.detached(priority: .userInitiated) { try snapshot.branch(through: index) }.value
                    guard let self, self.navigationController?.topViewController === self else { return }
                    try self.history.save(copy)
                    let next = try ChatSession(chat: copy, history: self.history, auth: self.auth)
                    let page = ChatViewController(session: next, auth: self.auth, customTitle: nil)
                    self.navigationController?.pushViewController(page, animated: true)
                } catch { self?.setStatus("Не удалось создать ветку.".igpt) }
            }
        }
        let reply = UIAction(title: "Ответить".igpt, image: UIImage(systemName: "arrowshape.turn.up.left"),
                             attributes: message.text.isEmpty ? .disabled : []) { [weak self] _ in self?.quote(message.text) }
        var actions = [reply, mark, branch]
        if message.role == .assistant {
            actions.append(UIAction(title: "Скопировать Markdown".igpt, image: UIImage(systemName: "doc.on.doc")) { _ in
                UIPasteboard.general.setItems([[UTType.plainText.identifier: message.text]], options: [.localOnly: true])
                ChatPreferences.feedback()
            })
        }
        return UIMenu(children: actions)
    }

    private func showIndex(_ section: Int) {
        guard !paging else { return }
        let page = ChatIndex(style: .insetGrouped)
        page.section = section
        page.snapshot = chat
        page.jump = { [weak self] row, pages in
            guard let self, !self.paging else { return }
            for older in pages.reversed() { self.session.prepend(older) }
            self.updateMessages(follow: false)
            guard self.chat.messages.indices.contains(row) else { return }
            self.table.scrollToRow(at: IndexPath(row: row, section: 0), at: .middle, animated: false)
        }
        present(UINavigationController(rootViewController: page), animated: true)
    }
}
