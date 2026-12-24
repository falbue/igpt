import UIKit

final class CodexCloudViewController: UIViewController, URLSessionTaskDelegate {
    private static let endpoint = URL(
        string: "https://codex-cloud-backend.chatgpt.com/oaiproto.codex_app_server_backend.ThreadService/ListThreads"
    )!
    private let status = bodyLabel("Проверьте доступ к облаку Codex с этого iPhone.")
    private let checkButton = UIButton(configuration: .filled())
    private let copyButton = UIButton(configuration: .plain())
    private var diagnostic: String?

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Codex"
        view.backgroundColor = appBackground
        status.textAlignment = .center

        checkButton.setTitle("Проверить подключение", for: .normal)
        checkButton.addTarget(self, action: #selector(checkConnection), for: .touchUpInside)
        copyButton.setTitle("Скопировать код", for: .normal)
        copyButton.addTarget(self, action: #selector(copyDiagnostic), for: .touchUpInside)
        copyButton.isHidden = true

        let stack = UIStackView(arrangedSubviews: [status, checkButton, copyButton])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)

        let safeArea = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: safeArea.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: safeArea.trailingAnchor, constant: -24),
            stack.centerYAnchor.constraint(equalTo: safeArea.centerYAnchor),
            checkButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            copyButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        ])
    }

    @objc private func checkConnection() {
        checkButton.isEnabled = false
        copyButton.isHidden = true
        status.text = "Подключение к Codex Cloud…"

        Task {
            let result = await probeCloud()
            diagnostic = result
            status.text = result
            checkButton.isEnabled = true
            copyButton.isHidden = false
            UIAccessibility.post(notification: .announcement, argument: result)
        }
    }

    private func probeCloud() async -> String {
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
        // Uncompressed gRPC frame. ListThreads requests one row in descending recency order.
        request.httpBody = Data([0, 0, 0, 0, 10, 0x10, 1, 0x18, 3, 0x20, 2, 0x28, 0, 0x32, 0])

        do {
            let (_, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { return "CODEX_RESPONSE_TYPE" }
            let grpc = http.value(forHTTPHeaderField: "grpc-status").flatMap(Int.init)
            let code = "CODEX_HTTP_\(http.statusCode)" + (grpc.map { " · GRPC_\($0)" } ?? "")
            if grpc == 16 || http.statusCode == 401 {
                return "\(code)\nСервис ответил и запросил авторизацию."
            }
            if grpc == 7 || http.statusCode == 403 {
                return "\(code)\nДоступ отклонён."
            }
            return "\(code)\nПолучен ответ на запрос без авторизации."
        } catch {
            return "CODEX_NETWORK_\((error as NSError).code)"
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
