import UIKit

final class ChatInstructionsController: UIViewController {
    private let account: String
    private let local: Bool
    private var settings: ChatInstructions
    private let save: (ChatInstructions) -> Bool
    private let roleButton = UIButton(configuration: .gray())
    private let input = UITextView()
    private let hint = bodyLabel()

    init(account: String, local: Bool, settings: ChatInstructions, save: @escaping (ChatInstructions) -> Bool) {
        self.account = account
        self.local = local
        self.settings = settings
        self.save = save
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = local ? "Инструкции чата".igpt : "Общие инструкции".igpt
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
            toggle.accessibilityLabel = "Учитывать общие инструкции".igpt
            toggle.addAction(UIAction { [weak self, weak toggle] _ in
                guard let self, let toggle else { return }
                self.settings.includeGeneral = toggle.isOn
                self.refreshRole()
            }, for: .valueChanged)
            let row = UIStackView(arrangedSubviews: [bodyLabel("Учитывать общие инструкции".igpt), toggle])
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
        let label = bodyLabel("Как отвечать".igpt)
        label.font = .preferredFont(forTextStyle: .headline)
        stack.addArrangedSubview(label)
        input.font = ChatPreferences.bodyFont()
        input.backgroundColor = .secondarySystemBackground
        input.textContainerInset = UIEdgeInsets(top: 12, left: 8, bottom: 12, right: 8)
        input.layer.cornerRadius = 12
        input.accessibilityLabel = label.text
        input.text = settings.text
        stack.addArrangedSubview(input)
        let detail = bodyLabel(local ? "Инструкции отправляются OpenAI с каждым запросом этого чата.".igpt :
            "Инструкции отправляются OpenAI по умолчанию во всех чатах этого аккаунта, включая временные.".igpt)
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
        roleButton.configuration?.title = settings.custom?.name ?? current?.title ?? "Роль из настроек".igpt
        hint.text = settings.custom?.body ?? current?.prompt
        hint.isHidden = (hint.text ?? "").isEmpty
        let defaults = roles.map { role in
            UIAction(title: role?.title ?? "Роль из настроек".igpt, state: settings.custom == nil && current == role ? .on : .off) { [weak self] _ in
                self?.settings.custom = nil
                self?.settings.role = role
                self?.refreshRole()
            }
        }
        let custom = ChatInstructions.Template.list(account, roles: true).map { item in
            UIAction(title: item.name, image: UIImage(systemName: item.symbol),
                     state: settings.custom == item ? .on : .off) { [weak self] _ in
                self?.settings.role = nil
                self?.settings.custom = item
                self?.refreshRole()
            }
        }
        roleButton.menu = UIMenu(children: defaults + custom)
    }

    @objc private func close() { dismiss(animated: !UIAccessibility.isReduceMotionEnabled) }

    @objc private func commit() {
        settings.text = (input.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if save(settings) {
            ChatPreferences.feedback()
            close()
        } else {
            let alert = UIAlertController(title: "Не удалось сохранить инструкции".igpt, message: nil, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Закрыть".igpt, style: .cancel))
            present(alert, animated: true)
        }
    }
}
