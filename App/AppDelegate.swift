import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    private let account = AccountViewController()
    private lazy var accountNavigation: UINavigationController = {
        let navigation = UINavigationController(rootViewController: account)
        navigation.isModalInPresentation = true
        return navigation
    }()

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        let sections = [
            ("Chat", "bubble.left", "Чаты пока недоступны."),
            ("DOT", "sparkle", "Интеграция DOT пока недоступна."),
            ("Codex", "terminal", "Интеграция Codex пока недоступна.")
        ]
        let tabs = UITabBarController()
        tabs.viewControllers = sections.enumerated().map { index, section in
            let (name, icon, message) = section
            let page = UIViewController()
            page.title = name
            page.view.backgroundColor = appBackground
            page.tabBarItem = UITabBarItem(title: name, image: UIImage(systemName: icon), tag: 0)
            if index == 0 {
                page.navigationItem.rightBarButtonItem = chatAccountButton()
            } else {
                page.navigationItem.rightBarButtonItem = UIBarButtonItem(
                    image: UIImage(systemName: "person.crop.circle"), style: .plain,
                    target: self, action: #selector(showAccount)
                )
                page.navigationItem.rightBarButtonItem?.accessibilityLabel = "Аккаунт"
            }
            let messageLabel = bodyLabel(message)
            messageLabel.textAlignment = .center
            page.view.addSubview(messageLabel)
            let safeArea = page.view.safeAreaLayoutGuide
            NSLayoutConstraint.activate([
                messageLabel.leadingAnchor.constraint(equalTo: safeArea.leadingAnchor, constant: 24),
                messageLabel.trailingAnchor.constraint(equalTo: safeArea.trailingAnchor, constant: -24),
                messageLabel.centerYAnchor.constraint(equalTo: safeArea.centerYAnchor)
            ])
            return UINavigationController(rootViewController: page)
        }

        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = tabs
        window.overrideUserInterfaceStyle = oledEnabled ? .dark : .unspecified
        window.makeKeyAndVisible()
        self.window = window
        account.loadSavedAvatar()
        return true
    }

    private func chatAccountButton() -> UIBarButtonItem {
        let button = UIButton(type: .system)
        button.accessibilityLabel = "Аккаунт и лимиты"
        button.addTarget(self, action: #selector(showAccount), for: .touchUpInside)
        let avatar = AccountAvatarView(diameter: 32)
        button.addSubview(avatar)
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: 44),
            button.heightAnchor.constraint(equalToConstant: 44),
            avatar.centerXAnchor.constraint(equalTo: button.centerXAnchor),
            avatar.centerYAnchor.constraint(equalTo: button.centerYAnchor)
        ])
        account.onAvatarChange = { [weak avatar] identity, image in
            avatar?.update(identity: identity, image: image)
        }
        return UIBarButtonItem(customView: button)
    }

    @objc private func showAccount() {
        window?.rootViewController?.present(accountNavigation, animated: !UIAccessibility.isReduceMotionEnabled)
    }
}

private var oledEnabled: Bool {
    UserDefaults.standard.bool(forKey: "oled")
}

private var appBackground: UIColor {
    UIColor { traits in
        if oledEnabled && traits.userInterfaceStyle == .dark { return .black }
        return .systemBackground.resolvedColor(with: traits)
    }
}

private func bodyLabel(_ text: String? = nil) -> UILabel {
    let label = UILabel()
    label.text = text
    label.font = .preferredFont(forTextStyle: .body)
    label.adjustsFontForContentSizeCategory = true
    label.numberOfLines = 0
    label.translatesAutoresizingMaskIntoConstraints = false
    return label
}

final class AccountViewController: UIViewController {
    var onAvatarChange: ((OpenAIIdentity?, UIImage?) -> Void)?

    private let auth = ChatGPTAuth()
    private var accounts: ChatGPTAccounts?
    private var busy = false
    private var statusMessage: String?
    private var confirmedPlan: (clientID: String, expiresAt: Date)?
    private let stack = UIStackView()
    private let profileAvatar = AccountAvatarView(diameter: 56)
    private var avatarAccount: ChatGPTAccount?
    private var avatarImage: UIImage?
    private var avatarTask: Task<Void, Never>?

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Аккаунт"
        NotificationCenter.default.addObserver(self, selector: #selector(restoreOnForeground(_:)),
                                               name: UIApplication.willEnterForegroundNotification, object: nil)
        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done, target: self,
                                                            action: #selector(close))
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)

        let safeArea = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: safeArea.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: safeArea.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: safeArea.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: safeArea.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -20),
            stack.centerXAnchor.constraint(equalTo: scroll.frameLayoutGuide.centerXAnchor),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -40)
        ])
        render()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        restore()
    }

    private func restore() {
        perform { [self] in
            accounts = nil
            let restored = try ChatGPTAccounts.load()
            accounts = restored
            updateAvatar(for: restored.current)
            guard accounts?.credentials != nil else {
                confirmedPlan = nil
                return
            }
            let credentials = try await freshCredentials()
            try await verifyPlan(for: credentials)
        }
    }

    @objc private func restoreOnForeground(_ notification: Notification) {
        if viewIfLoaded?.window != nil { restore() }
    }

    private func save(_ updated: ChatGPTAccounts) throws {
        try updated.save()
        accounts = updated
        updateAvatar(for: updated.current)
    }

    func loadSavedAvatar() {
        updateAvatar(for: (try? ChatGPTAccounts.load())?.current)
    }

    private func updateAvatar(for account: ChatGPTAccount?) {
        let address = account?.identity.picture
        let needsPhoto = avatarAccount?.clientID != account?.clientID || avatarAccount?.identity.picture != address
        avatarAccount = account
        if needsPhoto {
            avatarTask?.cancel()
            avatarTask = nil
            avatarImage = nil
        }
        showAvatar()
        if needsPhoto, let address {
            avatarTask = Task { [weak self] in
                let image = await AccountAvatarView.image(from: address)
                guard !Task.isCancelled, let self else { return }
                self.avatarImage = image
                self.avatarTask = nil
                self.showAvatar()
            }
        }
    }

    private func showAvatar() {
        profileAvatar.update(identity: avatarAccount?.identity, image: avatarImage)
        onAvatarChange?(avatarAccount?.identity, avatarImage)
    }

    private func freshCredentials() async throws -> ChatGPTCredentials {
        guard var updated = accounts, let credentials = updated.credentials else { throw AuthIssue.invalidGrant }
        if credentials.expiresAt.timeIntervalSinceNow > 30 { return credentials }
        do {
            let refreshed = try await auth.refresh(credentials)
            updated.credentials = refreshed
            try save(updated)
            return refreshed
        } catch AuthIssue.invalidGrant {
            updated.credentials = nil
            try save(updated)
            confirmedPlan = nil
            throw AuthIssue.invalidGrant
        }
    }

    private func isPlanConfirmed(for credentials: ChatGPTCredentials) -> Bool {
        confirmedPlan?.clientID == credentials.clientID &&
            confirmedPlan?.expiresAt == credentials.expiresAt &&
            credentials.expiresAt > Date()
    }

    private func verifyPlan(for credentials: ChatGPTCredentials) async throws {
        guard auth.allowsPlan(credentials), !isPlanConfirmed(for: credentials) else { return }
        try await auth.checkPlan(credentials)
        confirmedPlan = (credentials.clientID, credentials.expiresAt)
    }

    private func signIn(as account: ChatGPTAccount?) {
        guard let window = view.window, var updated = accounts else { return }
        perform { [self] in
            let (registered, credentials) = try await auth.signIn(window: window, account: account)
            if let index = updated.registered.firstIndex(where: { $0.clientID == registered.clientID }) {
                updated.registered[index] = registered
            } else {
                updated.registered.append(registered)
            }
            updated.credentials = credentials
            try save(updated)
            auth.registrationSaved(for: registered)
            confirmedPlan = nil
            try await verifyPlan(for: credentials)
        }
    }

    private func signOut() {
        guard var updated = accounts, let credentials = updated.credentials else { return }
        perform { [self] in
            let revoked = await auth.revoke(credentials)
            updated.credentials = nil
            try save(updated)
            confirmedPlan = nil
            statusMessage = revoked ? "Вы вышли из аккаунта." :
                "Вы вышли на этом устройстве. Отзыв сессии не подтверждён. Доступ можно отключить в настройках ChatGPT."
        }
    }

    private func perform(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        statusMessage = nil
        render()
        Task {
            defer {
                busy = false
                render()
            }
            do {
                try await operation()
            } catch {
                statusMessage = (error as? AuthIssue)?.errorDescription ?? AuthIssue.server.errorDescription
            }
        }
    }

    private func render() {
        view.backgroundColor = appBackground
        navigationItem.rightBarButtonItem?.isEnabled = !busy
        for item in stack.arrangedSubviews { item.removeFromSuperview() }

        if busy {
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.startAnimating()
            stack.addArrangedSubview(spinner)
            return
        }

        if let statusMessage { stack.addArrangedSubview(bodyLabel(statusMessage)) }

        if let credentials = accounts?.credentials, let account = accounts?.current {
            let profile = UIStackView(arrangedSubviews: [profileAvatar, bodyLabel(account.label)])
            profile.alignment = .center
            profile.spacing = 12
            stack.addArrangedSubview(profile)
            let status = credentials.expiresAt <= Date() ? "Сессия истекла." : "Аккаунт подключён."
            stack.addArrangedSubview(bodyLabel(status))
            if auth.allowsPlan(credentials) {
                if isPlanConfirmed(for: credentials) {
                    stack.addArrangedSubview(bodyLabel("Доступ к подписке подтверждён."))
                } else {
                    addButton("Повторить проверку подписки") { $0.restore() }
                }
            } else {
                stack.addArrangedSubview(bodyLabel("Подписка для запросов недоступна."))
                if credentials.expiresAt <= Date() {
                    addButton("Обновить сессию") { $0.restore() }
                }
            }
            addButton("Лимиты в ChatGPT") { _ in
                UIApplication.shared.open(URL(string: "https://chatgpt.com/settings/usage")!)
            }
            addButton("Выйти") { $0.signOut() }
        } else if let accounts {
            stack.addArrangedSubview(bodyLabel("Войдите через ChatGPT, чтобы подключить аккаунт."))
            for account in accounts.registered {
                addButton(account.label) { $0.signIn(as: account) }
            }
            addButton(accounts.registered.isEmpty ? "Войти через ChatGPT" : "Добавить аккаунт",
                      prominent: true) { $0.signIn(as: nil) }
        } else if statusMessage != nil {
            addButton("Повторить") { $0.restore() }
        }
        let oledSwitch = UISwitch()
        oledSwitch.isOn = oledEnabled
        oledSwitch.accessibilityLabel = "OLED-режим"
        oledSwitch.addTarget(self, action: #selector(toggleOLED(_:)), for: .valueChanged)
        let appearance = UIStackView(arrangedSubviews: [bodyLabel("OLED-режим"), oledSwitch])
        appearance.alignment = .center
        appearance.spacing = 12
        oledSwitch.setContentHuggingPriority(.required, for: .horizontal)
        stack.addArrangedSubview(appearance)
    }

    private func addButton(_ title: String, prominent: Bool = false,
                           action: @escaping (AccountViewController) -> Void) {
        var config: UIButton.Configuration = prominent ? .filled() : .tinted()
        config.title = title
        config.titleLineBreakMode = .byWordWrapping
        let button = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in
            if let self { action(self) }
        })
        stack.addArrangedSubview(button)
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
    }

    @objc private func toggleOLED(_ sender: UISwitch) {
        UserDefaults.standard.set(sender.isOn, forKey: "oled")
        view.window?.overrideUserInterfaceStyle = sender.isOn ? .dark : .unspecified
        render()
        // Force a new color resolution even if the system was already in dark mode.
        if let tabs = view.window?.rootViewController as? UITabBarController {
            for case let navigation as UINavigationController in tabs.viewControllers ?? [] {
                navigation.viewControllers.first?.view.backgroundColor = appBackground
            }
        }
    }

    @objc private func close() {
        dismiss(animated: !UIAccessibility.isReduceMotionEnabled)
    }
}
