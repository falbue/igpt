import UIKit

final class CodexCloudViewController: UIViewController, URLSessionTaskDelegate {
    private static let endpoint = URL(
        string: "https://codex-cloud-backend.chatgpt.com/oaiproto.codex_app_server_backend.ThreadService/ListThreads"
    )!
    private static let identity = URL(string: "https://auth.openai.com/api/accounts/v1/user-auth-credential/whoami")!
    private struct Account: Decodable {
        let chatgpt_account_id: String
        let chatgpt_account_is_fedramp: Bool
    }

    private let status = bodyLabel("Войдите в Codex, чтобы загрузить облачные задачи.")
    private let connectButton = UIButton(configuration: .filled())
    private let tokenButton = UIButton(configuration: .plain())
    private let browserButton = UIButton(configuration: .filled())
    private let cancelButton = UIButton(configuration: .tinted())
    private let tasks = UIStackView()
    private var deviceTask: Task<Void, Never>?
    private let checkButton = UIButton(configuration: .tinted())
    private let copyButton = UIButton(configuration: .plain())
    private var diagnostic: String?

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Codex"
        view.backgroundColor = appBackground
        status.textAlignment = .center

        connectButton.setTitle("Войти по коду устройства", for: .normal)
        connectButton.addTarget(self, action: #selector(requestDeviceCode), for: .touchUpInside)
        tokenButton.setTitle("Ввести персональный токен", for: .normal)
        tokenButton.addTarget(self, action: #selector(enterToken), for: .touchUpInside)
        browserButton.setTitle("Открыть страницу OpenAI", for: .normal)
        browserButton.addTarget(self, action: #selector(openConfirmationPage), for: .touchUpInside)
        browserButton.isHidden = true
        cancelButton.setTitle("Отменить вход", for: .normal)
        cancelButton.addTarget(self, action: #selector(cancelDeviceSignIn), for: .touchUpInside)
        cancelButton.isHidden = true
        tasks.axis = .vertical
        tasks.spacing = 12

        checkButton.setTitle("Проверить подключение", for: .normal)
        checkButton.addTarget(self, action: #selector(checkConnection), for: .touchUpInside)
        copyButton.setTitle("Скопировать код", for: .normal)
        copyButton.addTarget(self, action: #selector(copyDiagnostic), for: .touchUpInside)
        copyButton.isHidden = true

        let stack = UIStackView(arrangedSubviews: [status, connectButton, tokenButton, checkButton, browserButton, cancelButton, copyButton, tasks])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        view.addSubview(scroll)

        let safeArea = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: safeArea.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: safeArea.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: safeArea.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: safeArea.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 24),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -24),
            stack.centerXAnchor.constraint(equalTo: scroll.frameLayoutGuide.centerXAnchor),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -40),
            tasks.widthAnchor.constraint(equalTo: stack.widthAnchor),
            connectButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            tokenButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            browserButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            cancelButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            checkButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            copyButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        ])
    }

    @objc private func checkConnection() { load(token: nil) }

    @objc private func requestDeviceCode() {
        let clientID: String
        do {
            guard let id = try ChatGPTAccounts.load().current?.clientID else {
                status.text = "Сначала войдите через ChatGPT в настройках igpt."
                return
            }
            clientID = id
        } catch {
            display("CODEX_DEVICE_LOCAL_ACCOUNT")
            return
        }

        setBusy(true)
        status.text = "Запрашиваем код устройства…"
        deviceTask = Task { [weak self] in
            guard let self else { return }
            let session = self.makeSession()
            defer { session.finishTasksAndInvalidate() }
            let device = CodexDeviceSignIn(session: session, clientID: clientID)
            do {
                let code = try await device.requestCode()
                try Task.checkCancellation()
                let expires = ProcessInfo.processInfo.systemUptime + 900
                self.cancelButton.isHidden = false
                self.browserButton.isHidden = false
                self.status.text = "Код устройства: \(code.user_code)\nВведите его на странице OpenAI, затем вернитесь в igpt."
                let tokens = try await device.complete(code, expires: expires)
                let keys = try await device.fetchJWKS()
                let account = try OpenAIIdentity.verifyCodexAccount(tokens.id_token, jwks: keys, clientID: clientID)
                guard !tokens.access_token.isEmpty, tokens.access_token.utf8.allSatisfy({ (33...126).contains($0) }) else {
                    throw CodexDeviceSignIn.Failure(code: "CODEX_DEVICE_TOKEN_RESPONSE")
                }
                let (result, titles) = await self.probeCloud(token: tokens.access_token, accountID: account)
                try Task.checkCancellation()
                self.display(result, titles: titles)
            } catch {
                if !Task.isCancelled {
                    let code = (error as? CodexDeviceSignIn.Failure)?.code
                        ?? ((error as? URLError).map { "CODEX_DEVICE_NETWORK_\($0.errorCode)" } ?? "CODEX_DEVICE_IDENTITY")
                    self.display(code)
                }
            }
        }
    }

    @objc private func openConfirmationPage() {
        UIApplication.shared.open(CodexDeviceSignIn.confirmationURL)
    }

    @objc private func cancelDeviceSignIn() {
        deviceTask?.cancel()
        display("Вход отменён.")
        copyButton.isHidden = true
    }

    @objc private func enterToken() {
        let alert = UIAlertController(title: "Персональный токен Codex",
                                      message: "Введите токен, выданный OpenAI для Codex. Он используется для одного запроса и не сохраняется.",
                                      preferredStyle: .alert)
        alert.addTextField { field in
            field.isSecureTextEntry = true
            field.autocorrectionType = .no
            field.autocapitalizationType = .none
        }
        alert.addAction(UIAlertAction(title: "Отмена", style: .cancel))
        alert.addAction(UIAlertAction(title: "Загрузить", style: .default) { [weak self, weak alert] _ in
            guard let token = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !token.isEmpty, token.utf8.count <= 8192,
                  token.utf8.allSatisfy({ (33...126).contains($0) }) else {
                self?.status.text = "Введите действительный персональный токен Codex."
                return
            }
            alert?.textFields?.first?.text = nil
            self?.load(token: token)
        })
        present(alert, animated: !UIAccessibility.isReduceMotionEnabled)
    }

    private func setBusy(_ busy: Bool) {
        checkButton.isEnabled = !busy
        connectButton.isEnabled = !busy
        tokenButton.isEnabled = !busy
        if busy { copyButton.isHidden = true }
    }

    private func display(_ result: String, titles: [String]? = nil) {
        deviceTask = nil
        browserButton.isHidden = true
        cancelButton.isHidden = true
        setBusy(false)
        diagnostic = titles == nil ? result : nil
        status.text = result
        copyButton.isHidden = titles != nil
        for row in tasks.arrangedSubviews { row.removeFromSuperview() }
        for title in titles ?? [] { tasks.addArrangedSubview(bodyLabel(title)) }
        UIAccessibility.post(notification: .announcement, argument: result)
    }

    private func load(token: String?) {
        setBusy(true)
        status.text = "Подключение к Codex Cloud…"
        Task {
            let (result, titles) = await probeCloud(token: token)
            display(result, titles: titles)
        }
    }

    private func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 15
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }

    private func probeCloud(token: String?, accountID: String? = nil) async -> (String, [String]?) {
        let session = makeSession()
        defer { session.finishTasksAndInvalidate() }

        var request = URLRequest(url: Self.endpoint, timeoutInterval: 12)
        request.httpMethod = "POST"
        request.setValue("application/grpc", forHTTPHeaderField: "Content-Type")
        request.setValue("trailers", forHTTPHeaderField: "TE")
        let limit: UInt8 = token == nil ? 1 : 20
        request.httpBody = Data([0, 0, 0, 0, 10, 0x10, limit, 0x18, 3, 0x20, 2, 0x28, 0, 0x32, 0])

        do {
            if let token, let accountID {
                request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
                request.setValue(accountID, forHTTPHeaderField: "ChatGPT-Account-ID")
            } else if let token {
                var identityRequest = URLRequest(url: Self.identity, timeoutInterval: 12)
                identityRequest.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
                let (data, response) = try await session.data(for: identityRequest)
                guard let http = response as? HTTPURLResponse else { return ("CODEX_AUTH_RESPONSE", nil) }
                guard http.statusCode == 200 else { return ("CODEX_AUTH_HTTP_\(http.statusCode)", nil) }
                guard let account = try? JSONDecoder().decode(Account.self, from: data),
                      !account.chatgpt_account_is_fedramp,
                      !account.chatgpt_account_id.isEmpty,
                      account.chatgpt_account_id.utf8.allSatisfy({ (33...126).contains($0) }) else {
                    return ("CODEX_AUTH_ACCOUNT", nil)
                }
                request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
                request.setValue(account.chatgpt_account_id, forHTTPHeaderField: "ChatGPT-Account-ID")
            }

            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { return ("CODEX_RESPONSE_TYPE", nil) }
            let grpc = http.value(forHTTPHeaderField: "grpc-status").flatMap(Int.init)
            let code = "CODEX_HTTP_\(http.statusCode)" + (grpc.map { " · GRPC_\($0)" } ?? "")
            if grpc == 16 || http.statusCode == 401 {
                return ("\(code)\nСервис запросил авторизацию.", nil)
            }
            if grpc == 7 || http.statusCode == 403 {
                return ("\(code)\nДоступ отклонён.", nil)
            }
            guard token != nil else { return ("\(code)\nПолучен ответ на запрос без авторизации.", nil) }
            guard http.statusCode == 200, grpc == nil || grpc == 0,
                  http.value(forHTTPHeaderField: "Content-Type")?.lowercased().hasPrefix("application/grpc") == true,
                  let titles = try? CodexCloudResponse.titles(in: data) else {
                return ("\(code) · CODEX_NO_TASK_LIST", nil)
            }
            return (titles.isEmpty ? "Облачных задач пока нет." : "Облачные задачи", titles)
        } catch {
            return ("CODEX_NETWORK_\((error as NSError).code)", nil)
        }
    }

    @objc private func copyDiagnostic() {
        UIPasteboard.general.string = diagnostic
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask,
                                willPerformHTTPRedirection response: HTTPURLResponse,
                                newRequest request: URLRequest,
                                completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
