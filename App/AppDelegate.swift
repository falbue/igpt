import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    private let auth = ChatGPTAuth()
    private lazy var accountNavigation: UINavigationController = {
        let navigation = UINavigationController(rootViewController: AccountViewController(auth: auth))
        navigation.isModalInPresentation = true
        navigation.modalPresentationStyle = .fullScreen
        return navigation
    }()

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        let tabs = UITabBarController()
        let chats = ChatListViewController(auth: auth) { [weak self] in self?.showAccount() }
        let chatNavigation = UINavigationController(rootViewController: chats)
        chatNavigation.tabBarItem = UITabBarItem(title: "Chat", image: UIImage(systemName: "bubble.left"), tag: 0)
        let codex = UINavigationController(rootViewController: CodexCloudViewController())
        codex.tabBarItem = UITabBarItem(title: "Codex", image: UIImage(systemName: "terminal"), tag: 1)
        tabs.viewControllers = [chatNavigation, codex]

        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = tabs
        window.overrideUserInterfaceStyle = oledEnabled ? .dark : .unspecified
        window.makeKeyAndVisible()
        self.window = window
        return true
    }

    @objc private func showAccount() {
        window?.rootViewController?.present(accountNavigation, animated: !UIAccessibility.isReduceMotionEnabled)
    }
}

private var oledEnabled: Bool {
    UserDefaults.standard.bool(forKey: "oled")
}

var appBackground: UIColor {
    UIColor { traits in
        if oledEnabled && traits.userInterfaceStyle == .dark { return .black }
        return .systemBackground.resolvedColor(with: traits)
    }
}

func bodyLabel(_ text: String? = nil) -> UILabel {
    let label = UILabel()
    label.text = text
    label.font = .preferredFont(forTextStyle: .body)
    label.adjustsFontForContentSizeCategory = true
    label.numberOfLines = 0
    label.translatesAutoresizingMaskIntoConstraints = false
    return label
}

final class AccountViewController: UIViewController {
    private let auth: ChatGPTAuth
    private var accounts: ChatGPTAccounts?
    private var busy = false
    private var statusMessage: String?
    private var confirmedPlan: (clientID: String, expiresAt: Date)?
    private let stack = UIStackView()

    init(auth: ChatGPTAuth) {
        self.auth = auth
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Настройки"
        NotificationCenter.default.addObserver(self, selector: #selector(restoreOnForeground(_:)),
                                               name: UIApplication.willEnterForegroundNotification, object: nil)
        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done, target: self,
                                                            action: #selector(close))
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        stack.axis = .vertical
        stack.spacing = 20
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
            accounts = try ChatGPTAccounts.load()
            guard let clientID = accounts?.current?.clientID else {
                confirmedPlan = nil
                return
            }
            defer { accounts = (try? ChatGPTAccounts.load()) ?? accounts }
            let credentials = try await auth.freshCredentials(for: clientID)
            try await verifyPlan(for: credentials)
        }
    }

    @objc private func restoreOnForeground(_ notification: Notification) {
        if viewIfLoaded?.window != nil { restore() }
    }

    private func save(_ updated: ChatGPTAccounts) throws {
        try updated.save()
        accounts = updated
    }

    private func isPlanConfirmed(for credentials: ChatGPTCredentials) -> Bool {
        confirmedPlan?.clientID == credentials.clientID &&
            confirmedPlan?.expiresAt == credentials.expiresAt &&
            credentials.expiresAt > Date()
    }

    private func verifyPlan(for credentials: ChatGPTCredentials) async throws {
        guard auth.allowsPlan(credentials), !isPlanConfirmed(for: credentials) else { return }
        _ = try await auth.models(for: credentials)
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
        view.backgroundColor = oledEnabled ? appBackground : .systemGroupedBackground
        navigationItem.rightBarButtonItem?.isEnabled = !busy
        for item in stack.arrangedSubviews { item.removeFromSuperview() }

        if busy {
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.startAnimating()
            stack.addArrangedSubview(spinner)
            return
        }

        let account = addSection("Аккаунт ChatGPT")
        if let statusMessage { account.addArrangedSubview(settingsDetail(statusMessage)) }

        if let credentials = accounts?.credentials, let currentAccount = accounts?.current {
            account.addArrangedSubview(bodyLabel(currentAccount.label))
            let status = credentials.expiresAt <= Date() ? "Сессия истекла." : "Аккаунт подключён."
            account.addArrangedSubview(settingsDetail(status))
            if auth.allowsPlan(credentials) {
                if isPlanConfirmed(for: credentials) {
                    account.addArrangedSubview(settingsDetail("Доступ к подписке подтверждён."))
                } else {
                    addButton("Повторить проверку подписки", in: account) { $0.restore() }
                }
            } else {
                account.addArrangedSubview(settingsDetail("Подписка для запросов недоступна."))
                if credentials.expiresAt <= Date() {
                    addButton("Обновить сессию", in: account) { $0.restore() }
                }
            }
            addButton("Лимиты в ChatGPT", in: account) { _ in
                UIApplication.shared.open(URL(string: "https://chatgpt.com/settings/usage")!)
            }
            addButton("Выйти", in: account, destructive: true) { $0.signOut() }
        } else if let accounts {
            account.addArrangedSubview(settingsDetail("Войдите через ChatGPT, чтобы подключить аккаунт."))
            for registered in accounts.registered {
                addButton(registered.label, in: account) { $0.signIn(as: registered) }
            }
            addButton(accounts.registered.isEmpty ? "Войти через ChatGPT" : "Добавить аккаунт",
                      in: account, prominent: true) { $0.signIn(as: nil) }
        } else if statusMessage != nil {
            addButton("Повторить", in: account) { $0.restore() }
        }
        let oledSwitch = UISwitch()
        oledSwitch.isOn = oledEnabled
        oledSwitch.accessibilityLabel = "OLED-режим"
        oledSwitch.addTarget(self, action: #selector(toggleOLED(_:)), for: .valueChanged)
        let appearance = UIStackView(arrangedSubviews: [bodyLabel("OLED-режим"), oledSwitch])
        appearance.alignment = .center
        appearance.spacing = 12
        oledSwitch.setContentHuggingPriority(.required, for: .horizontal)
        addSection("Оформление").addArrangedSubview(appearance)
        if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
           let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String {
            addSection("О приложении").addArrangedSubview(settingsDetail("igpt \(version) · сборка \(build)"))
        }
    }

    private func addSection(_ title: String) -> UIStackView {
        let header = settingsDetail(title)
        header.accessibilityTraits.insert(.header)
        let group = UIStackView()
        group.axis = .vertical
        group.spacing = 8
        group.isLayoutMarginsRelativeArrangement = true
        group.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14)
        group.backgroundColor = .secondarySystemGroupedBackground
        group.layer.cornerRadius = 14
        group.layer.cornerCurve = .continuous

        let section = UIStackView(arrangedSubviews: [header, group])
        section.axis = .vertical
        section.spacing = 6
        stack.addArrangedSubview(section)
        return group
    }

    private func settingsDetail(_ text: String) -> UILabel {
        let label = bodyLabel(text)
        label.font = .preferredFont(forTextStyle: .footnote)
        label.textColor = .secondaryLabel
        return label
    }

    private func addButton(_ title: String, in section: UIStackView, prominent: Bool = false,
                           destructive: Bool = false,
                           action: @escaping (AccountViewController) -> Void) {
        var config: UIButton.Configuration = prominent ? .filled() : .tinted()
        if destructive { config.baseForegroundColor = .systemRed }
        config.title = title
        config.titleLineBreakMode = .byWordWrapping
        let button = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in
            if let self { action(self) }
        })
        section.addArrangedSubview(button)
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
