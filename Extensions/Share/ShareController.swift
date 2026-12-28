import UIKit
import UniformTypeIdentifiers

final class ShareController: UIViewController {
    private let status = UILabel()
    private let accept = UIButton(configuration: .filled())
    private var draft = ChatDraft()
    private var completed = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let image = UIImageView(image: UIImage(systemName: "square.and.arrow.down"))
        image.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 36)
        image.contentMode = .center
        let title = UILabel()
        title.font = .preferredFont(forTextStyle: .title2)
        title.text = "Черновик для igpt".igpt
        title.textAlignment = .center
        status.text = "Подготовка…".igpt
        status.font = .preferredFont(forTextStyle: .body)
        status.textAlignment = .center
        status.numberOfLines = 6
        accept.configuration?.title = "Сохранить в igpt".igpt
        accept.isEnabled = false
        accept.addTarget(self, action: #selector(save), for: .touchUpInside)
        let cancel = UIButton(type: .system, primaryAction: UIAction(title: "Отмена".igpt) { [weak self] _ in
            self?.extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
        })
        let stack = UIStackView(arrangedSubviews: [image, title, status, accept, cancel])
        stack.axis = .vertical
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -24),
            stack.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor),
            accept.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        ])
        let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
        let providers = items.flatMap { $0.attachments ?? [] }
        Task {
            do {
                guard !providers.isEmpty else { throw CocoaError(.fileReadUnsupportedScheme) }
                for provider in providers {
                    try await append(provider)
                    guard draft.attachments.count <= ChatAttachment.maxPerMessage,
                          draft.attachments.reduce(0, { $0 + $1.data.count }) <= ChatAttachment.maxConversationBytes,
                          draft.text.utf8.count <= ChatAttachment.maxTextBytes else {
                        throw CocoaError(.fileWriteOutOfSpace)
                    }
                }
                status.text = String(format: "Файлов — %@. Откройте список чатов igpt и нажмите «Импортировать». Отправка в ChatGPT — только вручную.".igpt, String(describing: draft.attachments.count))
                accept.isEnabled = !draft.text.isEmpty || !draft.attachments.isEmpty
            } catch {
                status.text = "Не удалось добавить материал. Поддерживаются текст, ссылки, фото, PDF и текстовые файлы. До 4 вложений и 12 МБ суммарно.".igpt
            }
        }
    }

    private func append(_ provider: NSItemProvider) async throws {
        let types = provider.registeredTypeIdentifiers.compactMap { UTType($0) }
        if types.contains(.fileURL) {
            let attachment: ChatAttachment = try await withCheckedThrowingContinuation { continuation in
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { value, error in
                    continuation.resume(with: Result {
                        guard let url = value as? URL, url.isFileURL else { throw error ?? CocoaError(.fileReadUnknown) }
                        return try ChatAttachment.importing(url)
                    })
                }
            }
            draft.attachments.append(attachment)
            return
        }
        let file = types.first { $0.conforms(to: .image) || $0.conforms(to: .pdf) ||
            $0.conforms(to: .json) || $0.conforms(to: .text) }
        if let file, !file.conforms(to: .plainText) || provider.suggestedName != nil {
            let name = provider.suggestedName
            let attachment: ChatAttachment = try await withCheckedThrowingContinuation { continuation in
                provider.loadFileRepresentation(forTypeIdentifier: file.identifier) { url, error in
                    continuation.resume(with: Result {
                        guard let url else { throw error ?? CocoaError(.fileReadUnknown) }
                        return try ChatAttachment.importing(url, name: name, typeHint: file)
                    })
                }
            }
            draft.attachments.append(attachment)
            return
        }
        let type: UTType = types.contains(.url) ? .url : .plainText
        let text: String = try await withCheckedThrowingContinuation { continuation in
            provider.loadItem(forTypeIdentifier: type.identifier, options: nil) { value, error in
                if let url = value as? URL, !url.isFileURL {
                    continuation.resume(returning: url.absoluteString)
                } else if let string = value as? String {
                    continuation.resume(returning: string)
                } else if let data = value as? Data, let string = String(data: data, encoding: .utf8) {
                    continuation.resume(returning: string)
                } else {
                    continuation.resume(throwing: error ?? CocoaError(.fileReadUnknown))
                }
            }
        }
        draft.text = [draft.text, text].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    @objc private func save() {
        guard !completed else { return }
        do {
            try ShareInbox.shared().enqueue(draft)
            completed = true
            extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
        } catch {
            status.text = "Не удалось сохранить черновик. Проверьте доступ к общей папке igpt после установки через TrollStore.".igpt
        }
    }
}
