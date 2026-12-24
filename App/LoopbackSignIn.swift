import AuthenticationServices
import Network
import UIKit

@MainActor
final class LoopbackSignIn: NSObject, ASWebAuthenticationPresentationContextProviding {
    private static let path = "/auth/callback"
    private let window: UIWindow
    private var listener: NWListener?
    private var browser: ASWebAuthenticationSession?
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var timeout: DispatchWorkItem?
    private var completion: CheckedContinuation<[String: String], Error>?

    init(window: UIWindow) {
        self.window = window
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        window
    }

    func authorize(
        state: String,
        url: @escaping (String) -> URL
    ) async throws -> [String: String] {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters, on: .any)
        self.listener = listener
        return try await withCheckedThrowingContinuation { continuation in
            completion = continuation
            listener.stateUpdateHandler = { [weak self, weak listener] status in
                DispatchQueue.main.async {
                    guard let self, self.completion != nil else { return }
                    switch status {
                    case .ready:
                        guard let port = listener?.port, port != .any else {
                            self.finish(.failure(AuthIssue.callback))
                            return
                        }
                        guard self.browser == nil else { return }
                        let redirect = "http://127.0.0.1:\(port.rawValue)\(Self.path)"
                        self.open(url(redirect))
                    case .failed, .cancelled:
                        self.finish(.failure(AuthIssue.callback))
                    default:
                        break
                    }
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                DispatchQueue.main.async {
                    guard let self, self.completion != nil, self.connections.count < 8 else {
                        connection.cancel()
                        return
                    }
                    let id = ObjectIdentifier(connection)
                    self.connections[id] = connection
                    connection.start(queue: .main)
                    self.receive(connection, id: id, state: state, bytes: Data())
                    DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self, weak connection] in
                        if let connection, self?.connections[id] === connection { self?.close(id) }
                    }
                }
            }
            let timeout = DispatchWorkItem { [weak self] in
                self?.finish(.failure(AuthIssue.callback))
            }
            self.timeout = timeout
            DispatchQueue.main.asyncAfter(deadline: .now() + 300, execute: timeout)
            listener.start(queue: .main)
        }
    }

    private func open(_ url: URL) {
        // iOS 16 does not need to match the HTTP redirect. The loopback listener receives it.
        let browser = ASWebAuthenticationSession(url: url, callbackURLScheme: "io.github.falbue.igpt") { [weak self] _, error in
            let cancelled = (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin
            DispatchQueue.main.async {
                self?.finish(.failure(cancelled ? AuthIssue.cancelled : AuthIssue.callback))
            }
        }
        browser.presentationContextProvider = self
        self.browser = browser
        if !browser.start() {
            finish(.failure(AuthIssue.callback))
        }
    }

    private func receive(_ connection: NWConnection, id: ObjectIdentifier, state: String, bytes: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192 - bytes.count) {
            [weak self, weak connection] data, _, ended, error in
            DispatchQueue.main.async {
                guard let self, let connection, self.connections[id] === connection else { return }
                var request = bytes
                if let data { request.append(data) }
                if request.range(of: Data("\r\n\r\n".utf8)) != nil {
                    self.respond(to: connection, id: id, callback: Self.callback(from: request, state: state))
                } else if ended || error != nil || request.count >= 8192 {
                    self.close(id)
                } else {
                    self.receive(connection, id: id, state: state, bytes: request)
                }
            }
        }
    }

    private func respond(to connection: NWConnection, id: ObjectIdentifier, callback: [String: String]?) {
        let status = callback == nil ? "400 Bad Request" : "200 OK"
        let response = "HTTP/1.1 \(status)\r\nConnection: close\r\nCache-Control: no-store\r\nContent-Length: 0\r\n\r\n"
        connection.send(content: Data(response.utf8), completion: .contentProcessed { [weak self] _ in
            DispatchQueue.main.async {
                self?.close(id)
                if let callback { self?.finish(.success(callback)) }
            }
        })
    }

    private static func callback(from request: Data, state: String) -> [String: String]? {
        let line = String(decoding: request.prefix { $0 != 13 }, as: UTF8.self)
        let fields = line.split(separator: " ")
        guard fields.count == 3, fields[0] == "GET", fields[1].hasPrefix(path + "?"),
              let url = URLComponents(string: "http://127.0.0.1" + String(fields[1])),
              let items = url.queryItems else { return nil }

        var values: [String: String] = [:]
        for item in items {
            guard values[item.name] == nil, let value = item.value else { return nil }
            values[item.name] = value
        }
        guard values["state"] == state, values["error"] != nil || values["code"] != nil else { return nil }
        return values
    }

    private func close(_ id: ObjectIdentifier) {
        connections.removeValue(forKey: id)?.cancel()
    }

    private func finish(_ result: Result<[String: String], Error>) {
        guard let completion else { return }
        self.completion = nil
        timeout?.cancel()
        timeout = nil
        listener?.cancel()
        listener = nil
        connections.values.forEach { $0.cancel() }
        connections.removeAll()
        browser?.cancel()
        browser = nil
        completion.resume(with: result)
    }
}
