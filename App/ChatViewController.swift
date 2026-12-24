import PhotosUI
import UniformTypeIdentifiers
import UIKit

final class ChatViewController: UIViewController, UITableViewDataSource, UITextViewDelegate,
                                PHPickerViewControllerDelegate, UIDocumentPickerDelegate {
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
    private let modelButton = UIBarButtonItem(image: UIImage(systemName: "slider.horizontal.3"), style: .plain,
                                             target: nil, action: nil)
    private let attachmentButton = UIButton(type: .system)
    private let microphone = UIButton(type: .system)
    private let attachmentList = UIStackView()
    private let voiceRecorder = ChatVoiceRecorder()
    private var attachmentImport = false
    private var recordingTask: Task<Void, Never>?
    private var outgoingAttachmentDraft: ChatRecord?
    private var isRecordingVoice = false
    private var attachments: [ChatAttachment] = []
    private var models: [ChatModel] = []
    private var activeModel: ChatModel?
    private var catalogTask: Task<Void, Never>?
    private var generation: (id: UUID, task: Task<Void, Never>)?
    private var draftReply = ""
    private var displayedDraft = ""
    private var lastRender: TimeInterval = 0
    private var pendingRender: Task<Void, Never>?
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
        modelButton.accessibilityLabel = "Модель чата"
        navigationItem.rightBarButtonItem = modelButton
        view.backgroundColor = appBackground
        table.backgroundColor = .clear
        table.separatorStyle = .none
        table.keyboardDismissMode = .interactive
        table.dataSource = self
        table.register(ChatMessageCell.self, forCellReuseIdentifier: "message")
        table.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(table)

        composer.font = ChatPreferences.bodyFont()
        composer.adjustsFontForContentSizeCategory = true
        composer.backgroundColor = .secondarySystemBackground
        composer.layer.cornerRadius = 16
        composer.layer.cornerCurve = .continuous
        composer.textContainerInset = UIEdgeInsets(top: 10, left: 8, bottom: 10, right: 8)
        composer.accessibilityLabel = "Сообщение"
        composer.delegate = self
        placeholder.textColor = .secondaryLabel
        placeholder.isAccessibilityElement = false
        placeholder.isUserInteractionEnabled = false

        configure(submit, "Отправить", action: #selector(sendOrStop))
        configure(retry, "Повторить запрос", action: #selector(retryResponse))
        configure(reloadModels, "Повторить подключение", action: #selector(loadModels))
        configure(limits, "Лимиты в ChatGPT", action: #selector(openLimits))
        status.font = .preferredFont(forTextStyle: .footnote)
        status.textColor = .secondaryLabel

        attachmentButton.setImage(UIImage(systemName: "paperclip"), for: .normal)
        attachmentButton.accessibilityLabel = "Прикрепить"
        attachmentButton.showsMenuAsPrimaryAction = true
        attachmentButton.menu = UIMenu(children: [
            UIAction(title: "Фото", image: UIImage(systemName: "photo")) { [weak self] _ in self?.pickPhoto() },
            UIAction(title: "Файл", image: UIImage(systemName: "doc")) { [weak self] _ in self?.pickFile() }
        ])
        microphone.addTarget(self, action: #selector(toggleVoiceRecording), for: .touchUpInside)
        attachmentList.axis = .vertical
        attachmentList.spacing = 2
        attachmentList.isHidden = true

        let row = UIStackView(arrangedSubviews: [attachmentButton, composer, microphone, submit])
        row.alignment = .bottom
        row.spacing = 8
        let panel = UIStackView(arrangedSubviews: [status, limits, reloadModels, retry, attachmentList, row])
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
            microphone.widthAnchor.constraint(equalToConstant: 44),
            attachmentButton.heightAnchor.constraint(equalToConstant: 44),
            microphone.heightAnchor.constraint(equalToConstant: 44),
            submit.heightAnchor.constraint(equalToConstant: 44),
            placeholder.leadingAnchor.constraint(equalTo: composer.leadingAnchor, constant: 13),
            placeholder.trailingAnchor.constraint(equalTo: composer.trailingAnchor, constant: -13),
            placeholder.topAnchor.constraint(equalTo: composer.topAnchor, constant: 10)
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
        cancelVoiceRecording()
        ChatVoicePlaybackButton.stopCurrent()
        stopResponse()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if isViewLoaded, previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory {
            composer.font = ChatPreferences.bodyFont()
            table.reloadData()
        }
    }

    @objc private func stopOnBackground(_ notification: Notification) {
        cancelVoiceRecording()
        ChatVoicePlaybackButton.stopCurrent()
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
            }
            do {
                let credentials = try await auth.freshCredentials(for: history.clientID)
                let catalog = try await auth.models(for: credentials)
                models = catalog
                let preferred = ChatPreferences.preferredModel(for: history.clientID)
                let configurable = catalog.filter { !$0.efforts.isEmpty }
                let model = catalog.first { $0.slug == chat.model }
                    ?? catalog.first { $0.slug == preferred }
                    ?? configurable.first { $0.slug == "gpt-6.2-sol" }
                    ?? configurable.first
                    ?? catalog.first
                activeModel = model
                updateModelMenu()
                chat.model = model?.slug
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
        submit.isEnabled = generating || (available && !attachmentImport && !isRecordingVoice && (!typedMessage.isEmpty || !attachments.isEmpty))
        attachmentButton.isEnabled = !generating && !attachmentImport && !isRecordingVoice && attachments.count < ChatAttachment.maxPerMessage
        table.isUserInteractionEnabled = !isRecordingVoice
        microphone.isEnabled = !generating
        microphone.setImage(UIImage(systemName: isRecordingVoice ? "stop.circle.fill" : "mic"), for: .normal)
        microphone.tintColor = isRecordingVoice ? .systemRed : view.tintColor
        microphone.accessibilityLabel = isRecordingVoice ? "Остановить запись" : "Записать голосовое сообщение"
        modelButton.isEnabled = !generating && !models.isEmpty
        retry.isHidden = generating || !available ||
            !(chat.messages.last?.role == .user || chat.messages.last?.interrupted == true)
        reloadModels.isHidden = available || catalogTask != nil
        placeholder.isHidden = !(composer.text ?? "").isEmpty
    }

    private func updateModelMenu() {
        let title = activeModel?.slug ?? "Модель чата"
        modelButton.accessibilityValue = activeModel?.slug
        modelButton.menu = UIMenu(title: title, children: models.map { model in
            UIAction(title: model.slug, state: model.slug == activeModel?.slug ? .on : .off) { [weak self] _ in
                guard let self, self.generation == nil else { return }
                var updated = self.chat
                updated.model = model.slug
                guard self.save(updated) else { return }
                self.activeModel = model
                self.updateModelMenu()
                self.updateControls()
            }
        })
    }

    @objc private func toggleVoiceRecording() {
        guard generation == nil, !attachmentImport else { return }
        if isRecordingVoice {
            if recordingTask != nil { cancelVoiceRecording() } else { voiceRecorder.stop() }
            return
        }
        guard attachments.count < ChatAttachment.maxPerMessage,
              !attachments.contains(where: { $0.kind == .audio }) else { return }
        ChatVoicePlaybackButton.stopCurrent()
        isRecordingVoice = true
        composer.resignFirstResponder()
        updateControls()
        recordingTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.voiceRecorder.start { [weak self] result in
                    guard let self, self.isRecordingVoice else { return }
                    self.isRecordingVoice = false
                    self.completeImport(result)
                }
                self.recordingTask = nil
            } catch {
                if Task.isCancelled { return }
                self.cancelVoiceRecording()
                self.show(error)
            }
        }
    }

    private func cancelVoiceRecording() {
        if isRecordingVoice {
            recordingTask?.cancel()
            recordingTask = nil
            voiceRecorder.cancel()
            isRecordingVoice = false
            updateControls()
        }
    }

    private func pickPhoto() {
        cancelVoiceRecording()
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = 1
        config.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = self
        present(picker, animated: !UIAccessibility.isReduceMotionEnabled)
    }

    private func pickFile() {
        cancelVoiceRecording()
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
        let name = provider.suggestedName
        provider.loadFileRepresentation(forTypeIdentifier: type) { [weak self] url, error in
            let result = Result {
                guard let url else { throw error ?? CocoaError(.fileReadUnknown) }
                return try ChatAttachment.importing(url, name: name, isPhoto: true)
            }
            Task { @MainActor in self?.completeImport(result) }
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

    private func completeImport(_ result: Result<ChatAttachment, Error>) {
        attachmentImport = false
        defer { updateControls() }
        switch result {
        case let .success(attachment):
            let existing = chat.messages.flatMap { $0.attachments ?? [] } + attachments
            let total = existing.reduce(attachment.data.count) { $0 + $1.data.count }
            guard attachments.count < ChatAttachment.maxPerMessage, total <= ChatAttachment.maxConversationBytes else {
                setStatus("Достигнут лимит вложений. Удалите вложение из черновика или создайте новый чат.")
                return
            }
            attachments.append(attachment)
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
                self.refreshAttachmentList()
                self.updateControls()
            })
            remove.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
            remove.accessibilityLabel = "Удалить \(attachment.name)"
            remove.widthAnchor.constraint(equalToConstant: 44).isActive = true
            remove.heightAnchor.constraint(equalToConstant: 44).isActive = true
            let preview = attachment.kind == .audio ? ChatVoicePlaybackButton(recording: attachment.data) as UIView : label
            let row = UIStackView(arrangedSubviews: [preview, remove])
            row.alignment = .center
            attachmentList.addArrangedSubview(row)
        }
    }

    @objc private func sendOrStop() {
        if generation != nil {
            stopResponse()
            return
        }
        let text = typedMessage
        guard (!text.isEmpty || !attachments.isEmpty), !attachmentImport, let model = activeModel else { return }
        cancelVoiceRecording()
        let previous = chat
        var updated = chat
        updated.add(ChatMessage(role: .user, text: text, attachments: attachments.isEmpty ? nil : attachments))
        guard save(updated) else { return }
        if !attachments.isEmpty { outgoingAttachmentDraft = previous }
        composer.text = ""
        attachments.removeAll()
        refreshAttachmentList()
        composer.resignFirstResponder()
        startResponse(model: model)
    }

    @objc private func retryResponse() {
        guard generation == nil, let model = activeModel else { return }
        startResponse(model: model)
    }

    @objc private func openLimits() {
        UIApplication.shared.open(URL(string: "https://chatgpt.com/settings/usage")!)
    }

    private func startResponse(model: ChatModel) {
        let messages = chat.messages
        let effort = model.efforts.first
        setStatus("Ожидание ответа…")
        draftReply = ""
        displayedDraft = ""
        lastRender = 0
        let id = UUID()
        let task = Task { [weak self] in
            guard let self else { return }
            do {
                let text = try await auth.stream(model: model.slug, effort: effort, messages: messages, clientID: history.clientID) {
                    [weak self] delta in
                    if self?.generation?.id == id { self?.receive(delta) }
                }
                guard generation?.id == id else { return }
                draftReply = text
                setStatus(nil)
                finishResponse(completed: true)
            } catch {
                guard generation?.id == id else { return }
                restoreRejectedAttachmentDraft()
                show(error)
                finishResponse(completed: false)
            }
        }
        generation = (id, task)
        updateControls()
        updateMessages(follow: true)
    }

    private func stopResponse() {
        guard let generation else { return }
        generation.task.cancel()
        setStatus("Ответ остановлен.")
        finishResponse(completed: false)
    }

    private func restoreRejectedAttachmentDraft() {
        guard draftReply.isEmpty, let previous = outgoingAttachmentDraft,
              let message = chat.messages.last, let sent = message.attachments,
              save(previous) else { return }
        if composer.text?.isEmpty != false {
            composer.text = message.text
        } else if !message.text.isEmpty {
            composer.text = message.text + "\n" + (composer.text ?? "")
        }
        attachments = sent
        refreshAttachmentList()
    }

    private func finishResponse(completed: Bool) {
        outgoingAttachmentDraft = nil
        pendingRender?.cancel()
        pendingRender = nil
        lastRender = 0
        let follow = nearBottom
        if !draftReply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            var updated = chat
            updated.add(ChatMessage(role: .assistant, text: draftReply, interrupted: !completed))
            if !save(updated) { chat = updated }
        }
        draftReply = ""
        displayedDraft = ""
        generation = nil
        updateControls()
        updateMessages(follow: follow && ChatPreferences.followsResponse)
    }

    private func receive(_ delta: String) {
        draftReply.append(delta)
        guard pendingRender == nil else { return }
        let delay = 0.16 - (ProcessInfo.processInfo.systemUptime - lastRender)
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
        guard displayedDraft != draftReply else { return }
        let inserting = displayedDraft.isEmpty
        displayedDraft = draftReply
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
        let count = chat.messages.count + (displayedDraft.isEmpty ? 0 : 1)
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
        return cell
    }
}
