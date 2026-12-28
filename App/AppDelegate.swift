import UIKit
import LocalAuthentication

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    private let appLock = AppLock()
    private weak var list: ChatListViewController?
    private var pendingRoute: ChatRoute?
    private let auth = ChatGPTAuth()
    private lazy var accountNavigation: UINavigationController = {
        let navigation = UINavigationController(rootViewController: AccountViewController(auth: auth))
        navigation.isModalInPresentation = true
        navigation.modalPresentationStyle = .fullScreen
        return navigation
    }()

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        let chats = ChatListViewController(auth: auth) { [weak self] in self?.showAccount() }
        list = chats
        chats.onReady = { [weak self] in self?.openPendingRoute() }
        appLock.onReveal = { [weak self] in self?.openPendingRoute() }
        let chatNavigation = UINavigationController(rootViewController: chats)

        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = chatNavigation
        ChatPreferences.apply(to: window)
        self.window = window
        GenerationStatus.reset()
        // Discard protected export files left behind by an interrupted document picker.
        let temp = FileManager.default.temporaryDirectory
        if let files = try? FileManager.default.contentsOfDirectory(at: temp, includingPropertiesForKeys: nil) {
            for file in files where file.pathExtension == "igpt" && file.lastPathComponent.hasPrefix("igpt-") {
                let name = file.deletingPathExtension().lastPathComponent.dropFirst(5)
                if UUID(uuidString: String(name)) != nil { try? FileManager.default.removeItem(at: file) }
            }
        }
        application.shortcutItems = [
            UIApplicationShortcutItem(type: ChatRoute.new.rawValue, localizedTitle: "Новый чат".igpt, localizedSubtitle: nil,
                                      icon: UIApplicationShortcutIcon(systemImageName: "square.and.pencil"), userInfo: nil),
            UIApplicationShortcutItem(type: ChatRoute.temporary.rawValue, localizedTitle: "Временный чат".igpt, localizedSubtitle: nil,
                                      icon: UIApplicationShortcutIcon(systemImageName: "clock"), userInfo: nil),
            UIApplicationShortcutItem(type: ChatRoute.scan.rawValue, localizedTitle: "Текст с фото".igpt, localizedSubtitle: nil,
                                      icon: UIApplicationShortcutIcon(systemImageName: "text.viewfinder"), userInfo: nil)
        ]
        let shortcut = options?[.shortcutItem] as? UIApplicationShortcutItem
        if let shortcut { pendingRoute = ChatRoute(rawValue: shortcut.type) }
        appLock.launch(window)
        return shortcut == nil
    }

    func application(_ application: UIApplication, performActionFor shortcutItem: UIApplicationShortcutItem,
                     completionHandler: @escaping (Bool) -> Void) {
        guard let route = ChatRoute(rawValue: shortcutItem.type) else { completionHandler(false); return }
        request(route)
        completionHandler(true)
    }

    func applicationDidReceiveMemoryWarning(_ application: UIApplication) {
        ChatSVGPreview.clearCache()
        auth.clearNetworkCache()
    }

    func applicationWillResignActive(_ application: UIApplication) { appLock.shield() }

    func applicationDidEnterBackground(_ application: UIApplication) { appLock.lock() }

    func applicationDidBecomeActive(_ application: UIApplication) {
        appLock.activate()
        openPendingRoute()
    }

    func application(_ app: UIApplication, open url: URL,
                     options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
        guard let route = ChatRoute.parse(url) else { return false }
        request(route)
        return true
    }

    func request(_ route: ChatRoute) {
        pendingRoute = route
        openPendingRoute()
    }

    private func openPendingRoute() {
        guard let route = pendingRoute, let list, let navigation = list.navigationController,
              window?.isKeyWindow == true, UIApplication.shared.applicationState == .active,
              list.isViewLoaded, navigation.presentedViewController == nil,
              navigation.transitionCoordinator == nil else { return }
        if let page = navigation.topViewController as? ChatViewController, page.isTemporary {
            pendingRoute = nil
            let alert = UIAlertController(title: "Закрыть временный чат?".igpt,
                                          message: "Текущий диалог исчезнет, а генерация остановится.".igpt,
                                          preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Остаться".igpt, style: .cancel))
            alert.addAction(UIAlertAction(title: "Закрыть и продолжить".igpt, style: .destructive) { [weak self] _ in
                self?.pendingRoute = route
                navigation.popToRootViewController(animated: false)
            })
            page.present(alert, animated: true)
            return
        }
        if navigation.topViewController !== list {
            navigation.popToRootViewController(animated: false)
            return
        }
        pendingRoute = nil
        list.launch(route)
    }

    @objc private func showAccount() {
        window?.rootViewController?.present(accountNavigation, animated: !UIAccessibility.isReduceMotionEnabled)
    }
}

var groupedBackground: UIColor {
    ChatPreferences.theme == .oled ? appBackground : .systemGroupedBackground
}

var appBackground: UIColor {
    UIColor { traits in
        if ChatPreferences.theme == .oled && traits.userInterfaceStyle == .dark { return .black }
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
    private var models: [ChatModel] = []

    init(auth: ChatGPTAuth) {
        self.auth = auth
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Настройки".igpt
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
            models = []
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
        guard auth.allowsPlan(credentials), models.isEmpty || !isPlanConfirmed(for: credentials) else { return }
        models = try await auth.models(for: credentials)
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
            auth.sessions.stopAll()
            let revoked = await auth.revoke(credentials)
            models = []
            updated.credentials = nil
            try save(updated)
            confirmedPlan = nil
            statusMessage = revoked ? "Вы вышли из аккаунта.".igpt :
                "Вы вышли на этом устройстве. Отзыв сессии не подтверждён. Доступ можно отключить в настройках ChatGPT.".igpt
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
                Diagnostics.record(error)
                statusMessage = (error as? AuthIssue)?.errorDescription ?? AuthIssue.server.errorDescription
            }
        }
    }

    private func render() {
        view.backgroundColor = groupedBackground
        navigationItem.rightBarButtonItem?.isEnabled = !busy
        for item in stack.arrangedSubviews { item.removeFromSuperview() }

        if busy {
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.startAnimating()
            stack.addArrangedSubview(spinner)
            return
        }

        let account = addSection("Аккаунт ChatGPT".igpt)
        if let statusMessage { account.addArrangedSubview(settingsDetail(statusMessage)) }

        if let credentials = accounts?.credentials, let currentAccount = accounts?.current {
            account.addArrangedSubview(bodyLabel(currentAccount.label))
            let status = credentials.expiresAt <= Date() ? "Сессия истекла.".igpt : "Аккаунт подключён.".igpt
            account.addArrangedSubview(settingsDetail(status))
            if auth.allowsPlan(credentials) {
                if isPlanConfirmed(for: credentials) {
                    account.addArrangedSubview(settingsDetail("Доступ к подписке подтверждён.".igpt))
                } else {
                    addButton("Повторить проверку подписки".igpt, in: account) { $0.restore() }
                }
            } else {
                account.addArrangedSubview(settingsDetail("Подписка для запросов недоступна.".igpt))
                if credentials.expiresAt <= Date() {
                    addButton("Обновить сессию".igpt, in: account) { $0.restore() }
                }
            }
            addButton("Лимиты в ChatGPT".igpt, in: account) { _ in
                UIApplication.shared.open(URL(string: "https://chatgpt.com/settings/usage")!)
            }
            addButton("Выйти".igpt, in: account, destructive: true) { $0.signOut() }
        } else if let accounts {
            account.addArrangedSubview(settingsDetail("Войдите через ChatGPT, чтобы подключить аккаунт.".igpt))
            for registered in accounts.registered {
                addButton(registered.label, in: account) { $0.signIn(as: registered) }
            }
            addButton(accounts.registered.isEmpty ? "Войти через ChatGPT".igpt : "Добавить аккаунт".igpt,
                      in: account, prominent: true) { $0.signIn(as: nil) }
        } else if statusMessage != nil {
            addButton("Повторить".igpt, in: account) { $0.restore() }
        }
        if let current = accounts?.current {
            let group = addSection("Персонализация".igpt)
            addButton("Локальная память".igpt, in: group) { controller in
                do {
                    let page = try WorkspaceEditor(history: ChatHistory(clientID: current.clientID))
                    controller.navigationController?.pushViewController(page, animated: true)
                } catch {
                    controller.statusMessage = "Не удалось прочитать память.".igpt
                    controller.render()
                }
            }
            for roles in [true, false] {
                addButton(roles ? "Мои роли".igpt : "Библиотека промптов".igpt, in: group) { controller in
                    controller.navigationController?.pushViewController(TemplateList(account: current.clientID, roles: roles), animated: true)
                }
            }
            let preferences = ChatInstructions.general(for: current.clientID)
            addButton("Роль и общие инструкции".igpt, in: group) { controller in
                let editor = ChatInstructionsController(account: current.clientID, local: false, settings: preferences) { value in
                    value.saveGeneral(for: current.clientID)
                    return true
                }
                let navigation = UINavigationController(rootViewController: editor)
                navigation.modalPresentationStyle = .fullScreen
                controller.present(navigation, animated: !UIAccessibility.isReduceMotionEnabled)
            }
            let role = preferences.custom?.name ?? preferences.role?.title ?? "Без роли".igpt
            group.addArrangedSubview(settingsDetail(role + (preferences.text.isEmpty ? "" : " · Инструкции заданы".igpt)))
        }
        if let current = accounts?.current, !models.isEmpty {
            let modelGroup = addSection("Чат".igpt)
            let selected = ChatPreferences.preferredModel(for: current.clientID)
            let options = [("Автоматически".igpt, nil as String?)] + ChatModel.choices(models).map { ($0.title, Optional($0.selectionID)) }
            addChoice("Модель по умолчанию".igpt, selection: options.first { $0.1 == selected }?.0 ?? "Автоматически".igpt,
                      options: options.map { ($0.0, $0.1 == selected) }, in: modelGroup) { index in
                ChatPreferences.setPreferredModel(options[index].1, for: current.clientID)
            }
            modelGroup.addArrangedSubview(settingsDetail("Instant выбирает доступную модель Instant или модель с минимальным уровнем рассуждения.".igpt))
        }

        let tools = addSection("Ввод и озвучка".igpt)
        addButton("Панель ввода, голос и уведомления".igpt, in: tools) { controller in
            controller.navigationController?.pushViewController(ChatToolSettings(style: .insetGrouped), animated: true)
        }
        let economy = addSection("Экономия и память".igpt)
        let contextPolicy = ChatContext.current
        let depths = ChatContext.depths
        let selected = contextPolicy.previousTurns ?? -1
        func depthLabel(_ depth: Int) -> String {
            switch depth {
            case -1: return "Вся ветка".igpt
            case 0: return "Только текущий запрос".igpt
            default: return "Предыдущих запросов с ответами — ".igpt + String(depth)
            }
        }
        addChoice("Контекст".igpt, selection: depthLabel(selected),
                  options: depths.map { (depthLabel($0), $0 == selected) }, in: economy) { index in
            UserDefaults.standard.set(depths[index], forKey: "chat.depth")
        }
        addToggle("Сокращать старую переписку".igpt, value: contextPolicy.shorten, in: economy) {
            UserDefaults.standard.set($0, forKey: "chat.shorten")
        }
        economy.addArrangedSubview(settingsDetail("В запрос попадают последние пары сообщений в пределах примерно 6 000 токенов, если включено сокращение. Текущий запрос и инструкции сохраняются целиком. Оценка для фото и PDF приблизительная.".igpt))
        addToggle("Краткое содержание".igpt, value: contextPolicy.digest, in: economy) {
            UserDefaults.standard.set($0, forKey: "chat.digest")
        }
        economy.addArrangedSubview(settingsDetail("При сокращении контекста добавляет выдержки из старых сообщений в пределах выбранной глубины. Работает на устройстве.".igpt))
        addToggle("Экономия при нагреве".igpt, value: ChatPreferences.heatProtection, in: economy) {
            ChatPreferences.heatProtection = $0
        }
        economy.addArrangedSubview(settingsDetail("При сильном нагреве текст обновляется реже, а новые изображения SVG не добавляются в кеш.".igpt))
        if let current = accounts?.current {
            addButton("Статистика и память".igpt, in: economy) { controller in
                let page = ChatResourcesController(account: current.clientID, auth: controller.auth)
                controller.navigationController?.pushViewController(page, animated: !UIAccessibility.isReduceMotionEnabled)
            }
        }

        let appearance = addSection("Оформление".igpt)
        let themes = ChatPreferences.Theme.allCases
        addChoice("Тема".igpt, selection: ChatPreferences.theme.rawValue,
                  options: themes.map { ($0.rawValue, $0 == ChatPreferences.theme) }, in: appearance) { index in
            ChatPreferences.theme = themes[index]
        }
        appearance.addArrangedSubview(settingsDetail("Акцент".igpt))
        addAccentPalette(to: appearance)
        let textSizes = ChatPreferences.TextSize.allCases
        addChoice("Текст чата".igpt, selection: ChatPreferences.textSize.rawValue,
                  options: textSizes.map { ($0.rawValue, $0 == ChatPreferences.textSize) }, in: appearance) { index in
            ChatPreferences.textSize = textSizes[index]
        }
        let fonts = ChatPreferences.Typeface.allCases
        addChoice("Шрифт".igpt, selection: ChatPreferences.typeface.rawValue,
                  options: fonts.map { ($0.rawValue, $0 == ChatPreferences.typeface) }, in: appearance) {
            ChatPreferences.typeface = fonts[$0]
        }
        let widths = ChatPreferences.Width.allCases
        addChoice("Мои сообщения".igpt, selection: ChatPreferences.width.rawValue,
                  options: widths.map { ($0.rawValue, $0 == ChatPreferences.width) }, in: appearance) {
            ChatPreferences.width = widths[$0]
        }
        let shapes = ChatPreferences.Shape.allCases
        addChoice("Углы сообщений".igpt, selection: ChatPreferences.shape.rawValue,
                  options: shapes.map { ($0.rawValue, $0 == ChatPreferences.shape) }, in: appearance) {
            ChatPreferences.shape = shapes[$0]
        }
        addPreview(to: appearance)
        addIcons()
        let controls = addSection("Управление".igpt)
        addToggle("Автопрокрутка ответа".igpt, value: ChatPreferences.followsResponse, in: controls) {
            ChatPreferences.followsResponse = $0
        }
        addToggle("Тактильная отдача".igpt, value: ChatPreferences.haptics, in: controls) {
            ChatPreferences.haptics = $0
            ChatPreferences.feedback()
        }
        let privacy = addSection("Конфиденциальность".igpt)
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        let method = context.biometryType == .touchID ? "Touch ID" : "Face ID"
        addButton((AppLock.enabled ? "Выключить ".igpt : "Включить ".igpt) + method, in: privacy) { controller in
            controller.changeLock()
        }
        privacy.addArrangedSubview(settingsDetail("Защита при запуске и возврате в приложение. Для разблокировки также доступен код iPhone.".igpt))
        let data = addSection("Данные".igpt)
        let currentID = accounts?.current?.clientID
        addButton("Данные и диагностика".igpt, in: data) { controller in
            let page = DataController(style: .insetGrouped)
            page.history = currentID.map { ChatHistory(clientID: $0) }
            page.sessions = controller.auth.sessions
            controller.navigationController?.pushViewController(page, animated: !UIAccessibility.isReduceMotionEnabled)
        }
        if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
           let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String {
            addSection("О приложении".igpt).addArrangedSubview(settingsDetail(String(format: "igpt %@ · сборка %@".igpt, String(describing: version), String(describing: build))))
        }
    }

    private func addAccentPalette(to section: UIStackView) {
        let accents = ChatPreferences.Accent.allCases
        for start in stride(from: 0, to: accents.count, by: 5) {
            let row = UIStackView()
            row.distribution = .fillEqually
            for accent in accents[start..<min(start + 5, accents.count)] {
                let selected = accent == ChatPreferences.accent
                let button = UIButton(type: .custom, primaryAction: UIAction { [weak self] _ in
                    guard let self else { return }
                    ChatPreferences.accent = accent
                    ChatPreferences.feedback()
                    ChatPreferences.apply(to: self.view.window)
                    self.render()
                    UIAccessibility.post(notification: .announcement, argument: String(format: "Выбран цвет: %@".igpt, String(describing: accent.rawValue.igpt)))
                })
                button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
                button.accessibilityLabel = accent.rawValue.igpt
                if selected { button.accessibilityTraits.insert(.selected) }

                let ring = UIView()
                ring.isUserInteractionEnabled = false
                ring.translatesAutoresizingMaskIntoConstraints = false
                ring.layer.cornerRadius = 16
                ring.layer.borderWidth = selected ? 2 : 0
                ring.layer.borderColor = UIColor.label.resolvedColor(with: traitCollection).cgColor
                button.addSubview(ring)

                let swatch = UIView()
                swatch.isUserInteractionEnabled = false
                swatch.translatesAutoresizingMaskIntoConstraints = false
                swatch.backgroundColor = accent.color
                swatch.layer.cornerRadius = 12
                ring.addSubview(swatch)
                NSLayoutConstraint.activate([
                    ring.centerXAnchor.constraint(equalTo: button.centerXAnchor),
                    ring.centerYAnchor.constraint(equalTo: button.centerYAnchor),
                    ring.widthAnchor.constraint(equalToConstant: 32),
                    ring.heightAnchor.constraint(equalToConstant: 32),
                    swatch.centerXAnchor.constraint(equalTo: ring.centerXAnchor),
                    swatch.centerYAnchor.constraint(equalTo: ring.centerYAnchor),
                    swatch.widthAnchor.constraint(equalToConstant: 24),
                    swatch.heightAnchor.constraint(equalToConstant: 24)
                ])
                row.addArrangedSubview(button)
            }
            section.addArrangedSubview(row)
        }
    }

    private func addChoice(_ title: String, selection: String, options: [(String, Bool)], in section: UIStackView,
                           onSelect: @escaping (Int) -> Void) {
        var config = UIButton.Configuration.gray()
        config.title = title
        config.subtitle = selection.igpt
        config.titleAlignment = .leading
        config.image = UIImage(systemName: "chevron.up.chevron.down")
        config.imagePlacement = .trailing
        config.imagePadding = 12
        let control = UIButton(configuration: config)
        control.contentHorizontalAlignment = .fill
        control.showsMenuAsPrimaryAction = true
        control.menu = UIMenu(title: title, children: options.enumerated().map { index, item in
            UIAction(title: item.0.igpt, state: item.1 ? .on : .off) { [weak self] _ in
                guard let self else { return }
                onSelect(index)
                ChatPreferences.feedback()
                ChatPreferences.apply(to: self.view.window)
                self.render()
            }
        })
        control.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        section.addArrangedSubview(control)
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

    @objc private func close() {
        dismiss(animated: !UIAccessibility.isReduceMotionEnabled)
    }
}

private extension AccountViewController {
    func addToggle(_ title: String, value: Bool, in section: UIStackView, changed: @escaping (Bool) -> Void) {
        let control = UISwitch()
        control.isOn = value
        control.accessibilityLabel = title
        control.addAction(UIAction { [weak control] _ in
            if let control { changed(control.isOn) }
        }, for: .valueChanged)
        let row = UIStackView(arrangedSubviews: [bodyLabel(title), control])
        row.alignment = .center
        row.spacing = 12
        control.setContentHuggingPriority(.required, for: .horizontal)
        section.addArrangedSubview(row)
    }

    func changeLock() {
        let enable = !AppLock.enabled
        Task {
            do {
                try await AppLock.configure(enabled: enable)
                render()
            } catch {
                guard view.window != nil else { return }
                let alert = UIAlertController(title: "Настройки защиты не изменены".igpt,
                                              message: error.localizedDescription, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "Закрыть".igpt, style: .cancel))
                present(alert, animated: true)
            }
        }
    }

    func addPreview(to section: UIStackView) {
        let sample = bodyLabel("Как выглядит моё сообщение?".igpt)
        sample.font = ChatPreferences.bodyFont()
        let bubble = UIStackView(arrangedSubviews: [sample])
        bubble.backgroundColor = .tertiarySystemFill
        bubble.layer.cornerRadius = ChatPreferences.shape.radius
        bubble.layer.cornerCurve = .continuous
        bubble.isLayoutMarginsRelativeArrangement = true
        bubble.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14)
        let row = UIStackView(arrangedSubviews: [UIView(), bubble])
        bubble.widthAnchor.constraint(equalTo: row.widthAnchor, multiplier: ChatPreferences.width.fraction).isActive = true
        section.addArrangedSubview(row)
    }

    func addIcons() {
        let section = addSection("Иконка приложения".igpt)
        guard UIApplication.shared.supportsAlternateIcons else {
            section.addArrangedSubview(settingsDetail("Смена иконки недоступна на этом устройстве.".igpt))
            return
        }
        let icons: [(String?, String)] = [(nil, "Основная".igpt), ("Lagoon", "Лагуна".igpt),
                                         ("Iris", "Ирис".igpt), ("Night", "Ночь".igpt)]
        let row = UIStackView()
        row.distribution = .fillEqually
        for (name, label) in icons {
            let selected = UIApplication.shared.alternateIconName == name
            let button = UIButton(type: .custom, primaryAction: UIAction { [weak self] _ in
                guard !selected else { return }
                UIApplication.shared.setAlternateIconName(name) { error in
                    DispatchQueue.main.async {
                        guard let self else { return }
                        self.render()
                        guard let error else { return }
                        let alert = UIAlertController(title: "Иконка не изменена".igpt,
                                                      message: error.localizedDescription, preferredStyle: .alert)
                        alert.addAction(UIAlertAction(title: "Закрыть".igpt, style: .cancel))
                        self.present(alert, animated: true)
                    }
                }
            })
            button.accessibilityLabel = label
            if selected { button.accessibilityTraits.insert(.selected) }
            let thumbnail = UIImageView(image: UIImage(named: (name ?? "AppIcon") + "Sample"))
            thumbnail.contentMode = .scaleAspectFit
            thumbnail.layer.cornerRadius = 11
            thumbnail.layer.cornerCurve = .continuous
            thumbnail.clipsToBounds = true
            thumbnail.translatesAutoresizingMaskIntoConstraints = false
            let ring = UIView()
            ring.layer.cornerRadius = 14
            ring.layer.cornerCurve = .continuous
            ring.layer.borderWidth = selected ? 2 : 0
            ring.layer.borderColor = ChatPreferences.accent.color.resolvedColor(with: traitCollection).cgColor
            ring.isUserInteractionEnabled = false
            ring.translatesAutoresizingMaskIntoConstraints = false
            ring.addSubview(thumbnail)
            button.addSubview(ring)
            NSLayoutConstraint.activate([
                button.heightAnchor.constraint(equalToConstant: 62),
                ring.centerXAnchor.constraint(equalTo: button.centerXAnchor),
                ring.centerYAnchor.constraint(equalTo: button.centerYAnchor),
                ring.widthAnchor.constraint(equalToConstant: 54),
                ring.heightAnchor.constraint(equalToConstant: 54),
                thumbnail.centerXAnchor.constraint(equalTo: ring.centerXAnchor),
                thumbnail.centerYAnchor.constraint(equalTo: ring.centerYAnchor),
                thumbnail.widthAnchor.constraint(equalToConstant: 46),
                thumbnail.heightAnchor.constraint(equalToConstant: 46)
            ])
            row.addArrangedSubview(button)
        }
        section.addArrangedSubview(row)
    }
}
