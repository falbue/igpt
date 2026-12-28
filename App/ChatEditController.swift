import UIKit

final class ChatEditController: UIViewController {
    private let input = UITextView()
    private let message: ChatMessage
    private let submit: (String) -> Void

    init(message: ChatMessage, submit: @escaping (String) -> Void) {
        self.message = message
        self.submit = submit
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Изменить сообщение".igpt
        view.backgroundColor = appBackground
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .cancel, target: self,
                                                           action: #selector(cancel))
        navigationItem.rightBarButtonItem = UIBarButtonItem(image: UIImage(systemName: "arrow.up.circle.fill"),
                                                            style: .done, target: self, action: #selector(send))
        navigationItem.rightBarButtonItem?.accessibilityLabel = "Отправить изменённое сообщение".igpt
        input.text = message.text
        input.font = ChatPreferences.bodyFont()
        input.backgroundColor = .secondarySystemBackground
        input.layer.cornerRadius = 12
        input.textContainerInset = UIEdgeInsets(top: 12, left: 8, bottom: 12, right: 8)
        let note = bodyLabel("Будет создан новый вариант. Исходная переписка сохранится.".igpt +
                             (message.supportedAttachments.isEmpty ? "" : " Вложения останутся в сообщении.".igpt))
        note.font = .preferredFont(forTextStyle: .footnote)
        note.textColor = .secondaryLabel
        let stack = UIStackView(arrangedSubviews: [note, input])
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            stack.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor, constant: -12)
        ])
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        input.becomeFirstResponder()
    }

    @objc private func cancel() { dismiss(animated: true) }

    @objc private func send() {
        let text = (input.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !message.supportedAttachments.isEmpty else { return }
        guard text != message.text else { cancel(); return }
        dismiss(animated: true) { [submit] in submit(text) }
    }
}
