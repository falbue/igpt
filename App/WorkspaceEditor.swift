import UIKit
import UniformTypeIdentifiers

final class WorkspaceEditor: UIViewController, UIDocumentPickerDelegate {
    private let history: ChatHistory
    private let folder: String?
    private var project: ChatProject
    private let input = UITextView()
    private let files = UIStackView()

    init(history: ChatHistory, folder: String? = nil) throws {
        self.history = history
        self.folder = folder
        if let folder, let id = try history.library().projects?[folder] {
            project = try history.project(id)
        } else {
            project = ChatProject(instructions: folder == nil ? try history.memory() : "")
        }
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { return nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = folder ?? "Локальная память".igpt
        view.backgroundColor = appBackground
        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .save, target: self, action: #selector(save))
        let hint = bodyLabel(folder == nil
            ? "Запишите сведения, которые нужны в обычных чатах этого аккаунта. Они передаются OpenAI вместе с общими инструкциями. Временные чаты их не используют. Лимит 8 КБ.".igpt
            : "Инструкции и файлы проекта передаются OpenAI при каждом запросе из этой папки и расходуют лимит подписки. До 4 файлов, всего 12 МБ.".igpt)
        hint.font = .preferredFont(forTextStyle: .footnote)
        hint.textColor = .secondaryLabel
        input.text = project.instructions
        input.font = ChatPreferences.bodyFont()
        input.backgroundColor = .secondarySystemGroupedBackground
        input.layer.cornerRadius = 14
        input.textContainerInset = UIEdgeInsets(top: 12, left: 8, bottom: 12, right: 8)
        files.axis = .vertical
        let stack = UIStackView(arrangedSubviews: [hint, input, files])
        if folder != nil {
            let add = UIButton(configuration: .tinted(), primaryAction: UIAction(title: "Добавить файл".igpt, image: UIImage(systemName: "paperclip")) { [weak self] _ in
                let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.image, .pdf, .text, .json])
                picker.delegate = self
                self?.present(picker, animated: true)
            })
            stack.addArrangedSubview(add)
            refresh()
        }
        let clear = UIButton(type: .system, primaryAction: UIAction(title: folder == nil ? "Очистить память".igpt : "Отключить проект".igpt) { [weak self] _ in
            self?.confirmClear()
        })
        clear.tintColor = .systemRed
        stack.addArrangedSubview(clear)
        stack.axis = .vertical
        stack.spacing = 12
        let scroll = UIScrollView()
        scroll.keyboardDismissMode = .interactive
        scroll.translatesAutoresizingMaskIntoConstraints = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -12),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            input.heightAnchor.constraint(equalToConstant: 220)
        ])
    }

    private func refresh() {
        files.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (index, file) in project.files.enumerated() {
            let button = UIButton(type: .system, primaryAction: UIAction(title: file.name, image: UIImage(systemName: "minus.circle")) { [weak self] _ in
                self?.project.files.remove(at: index)
                self?.refresh()
            })
            button.contentHorizontalAlignment = .leading
            files.addArrangedSubview(button)
        }
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        Task {
            do {
                let file = try await Task.detached { try ChatAttachment.importing(url) }.value
                var copy = project
                copy.files.append(file)
                try copy.validate()
                project = copy
                refresh()
            } catch { failure() }
        }
    }

    private func confirmClear() {
        let dialog = UIAlertController(title: "Удалить сохранённые данные?".igpt, message: "Переписка останется на устройстве.".igpt, preferredStyle: .alert)
        dialog.addAction(UIAlertAction(title: "Отмена".igpt, style: .cancel))
        dialog.addAction(UIAlertAction(title: "Удалить".igpt, style: .destructive) { [weak self] _ in self?.commit(clear: true) })
        present(dialog, animated: true)
    }

    @objc private func save() { commit(clear: false) }

    private func commit(clear: Bool) {
        do {
            project.instructions = input.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if let folder { try history.configure(clear ? nil : project, folder: folder) }
            else { try history.remember(clear ? "" : project.instructions) }
            navigationController?.popViewController(animated: true)
        } catch { failure() }
    }

    private func failure() {
        let alert = UIAlertController(title: "Не удалось сохранить данные".igpt, message: "Проверьте размер текста, формат и размер файлов.".igpt, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Закрыть".igpt, style: .cancel))
        present(alert, animated: true)
    }
}
