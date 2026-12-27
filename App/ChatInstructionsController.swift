import UIKit

final class ChatInstructionsController: UIViewController {
    private let local: Bool
    private var settings: ChatInstructions
    private let save: (ChatInstructions) -> Bool
    private let roleButton = UIButton(configuration: .gray())
    private let input = UITextView()
    private let hint = bodyLabel()

    init(local: Bool, settings: ChatInstructions, save: @escaping (ChatInstructions) -> Bool) {
        self.local = local
        self.settings = settings
        self.save = save
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = local ? "Инструкции чата" : "Общие инструкции"
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .cancel, target: self,
                                                           action: #selector(close))
        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .save, target: self,
                                                            action: #selector(commit))
        view.backgroundColor = appBackground
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 12
        if local {
            let toggle = UISwitch()
            toggle.isOn = settings.includeGeneral
            toggle.accessibilityLabel = "Учитывать общие инструкции"
            toggle.addAction(UIAction { [weak self, weak toggle] _ in
                guard let self, let toggle else { return }
                self.settings.includeGeneral = toggle.isOn
                self.refreshRole()
            }, for: .valueChanged)
            let row = UIStackView(arrangedSubviews: [bodyLabel("Учитывать общие инструкции"), toggle])
            row.alignment = .center
            row.spacing = 10
            stack.addArrangedSubview(row)
        }
        roleButton.showsMenuAsPrimaryAction = true
        roleButton.configuration?.image = UIImage(systemName: "chevron.up.chevron.down")
        roleButton.configuration?.imagePlacement = .trailing
        roleButton.configuration?.imagePadding = 8
        stack.addArrangedSubview(roleButton)
        hint.font = .preferredFont(forTextStyle: .footnote)
        hint.textColor = .secondaryLabel
        stack.addArrangedSubview(hint)
        refreshRole()
        let label = bodyLabel("Как отвечать")
        label.font = .preferredFont(forTextStyle: .headline)
        stack.addArrangedSubview(label)
        input.font = ChatPreferences.bodyFont()
        input.backgroundColor = .secondarySystemBackground
        input.textContainerInset = UIEdgeInsets(top: 12, left: 8, bottom: 12, right: 8)
        input.layer.cornerRadius = 12
        input.accessibilityLabel = label.text
        input.text = settings.text
        stack.addArrangedSubview(input)
        let detail = bodyLabel(local ? "Инструкции отправляются OpenAI с каждым запросом этого чата." :
            "Инструкции отправляются OpenAI по умолчанию во всех чатах этого аккаунта, включая временные.")
        detail.font = .preferredFont(forTextStyle: .footnote)
        detail.textColor = .secondaryLabel
        stack.addArrangedSubview(detail)
        let scroll = UIScrollView()
        scroll.keyboardDismissMode = .interactive
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        let fill = stack.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor, constant: -24)
        fill.priority = .defaultLow
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 12),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -12),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            fill,
            input.heightAnchor.constraint(greaterThanOrEqualToConstant: 140),
            roleButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        ])
    }

    private func refreshRole() {
        let inherit = local && settings.includeGeneral
        var roles = ChatInstructions.Role.allCases.map { Optional($0) }
        if inherit { roles.insert(nil, at: 0) }
        let current = settings.role ?? (inherit ? nil : ChatInstructions.Role.standard)
        roleButton.configuration?.title = current?.title ?? "Роль из настроек"
        hint.text = current?.prompt
        hint.isHidden = (hint.text ?? "").isEmpty
        roleButton.menu = UIMenu(children: roles.map { role in
            UIAction(title: role?.title ?? "Роль из настроек", state: current == role ? .on : .off) { [weak self] _ in
                self?.settings.role = role
                self?.refreshRole()
            }
        })
    }

    @objc private func close() { dismiss(animated: !UIAccessibility.isReduceMotionEnabled) }

    @objc private func commit() {
        settings.text = (input.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if save(settings) {
            ChatPreferences.feedback()
            close()
        } else {
            let alert = UIAlertController(title: "Не удалось сохранить инструкции", message: nil, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Закрыть", style: .cancel))
            present(alert, animated: true)
        }
    }
}
