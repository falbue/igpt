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

    private let status = bodyLabel("Подключите персональный токен Codex, выданный OpenAI, для загрузки задач.")
    private let connectButton = UIButton(configuration: .filled())
    private let tasks = UIStackView()
    private let checkButton = UIButton(configuration: .tinted())
    private let copyButton = UIButton(configuration: .plain())
    private var diagnostic: String?

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Codex"
        view.backgroundColor = appBackground
        status.textAlignment = .center

        connectButton.setTitle("Подключить Codex", for: .normal)
        connectButton.addTarget(self, action: #selector(enterToken), for: .touchUpInside)
        tasks.axis = .vertical
        tasks.spacing = 12

        checkButton.setTitle("Проверить подключение", for: .normal)
        checkButton.addTarget(self, action: #selector(checkConnection), for: .touchUpInside)
        copyButton.setTitle("Скопировать код", for: .normal)
        copyButton.addTarget(self, action: #selector(copyDiagnostic), for: .touchUpInside)
        copyButton.isHidden = true

        let stack = UIStackView(arrangedSubviews: [status, connectButton, checkButton, copyButton, tasks])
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
            checkButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            copyButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        ])
    }

    @objc private func checkConnection() { load(token: nil) }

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

    private func load(token: String?) {
        checkButton.isEnabled = false
        connectButton.isEnabled = false
        for row in tasks.arrangedSubviews { row.removeFromSuperview() }
        copyButton.isHidden = true
        status.text = "Подключение к Codex Cloud…"

        Task {
            let (result, titles) = await probeCloud(token: token)
            diagnostic = titles == nil ? result : nil
            status.text = result
            checkButton.isEnabled = true
            connectButton.isEnabled = true
            copyButton.isHidden = titles != nil
            for title in titles ?? [] { tasks.addArrangedSubview(bodyLabel(title)) }
            UIAccessibility.post(notification: .announcement, argument: result)
        }
    }

    private func probeCloud(token: String?) async -> (String, [String]?) {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 15
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        var request = URLRequest(url: Self.endpoint, timeoutInterval: 12)
        request.httpMethod = "POST"
        request.setValue("application/grpc", forHTTPHeaderField: "Content-Type")
        request.setValue("trailers", forHTTPHeaderField: "TE")
        let limit: UInt8 = token == nil ? 1 : 20
        request.httpBody = Data([0, 0, 0, 0, 10, 0x10, limit, 0x18, 3, 0x20, 2, 0x28, 0, 0x32, 0])

        do {
            if let token {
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
