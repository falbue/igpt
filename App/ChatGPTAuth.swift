import CryptoKit
import Foundation
import Security
import UIKit

enum AuthIssue: LocalizedError {
    case cancelled, callback, identity, permission, invalidGrant, network, keychain(OSStatus), server

    var errorDescription: String? {
        switch self {
        case .cancelled: return "Вход отменён."
        case .callback: return "Не удалось получить ответ от браузера."
        case .identity: return "Не удалось подтвердить аккаунт ChatGPT."
        case .permission: return "ChatGPT не предоставил разрешение на использование подписки."
        case .invalidGrant: return "Сессия истекла. Войдите снова."
        case .network: return "Не удалось связаться с OpenAI."
        case .keychain(let status): return "Ошибка Keychain (\(status))."
        case .server: return "OpenAI вернул неожиданный ответ."
        }
    }
}

struct ChatGPTAccount: Codable {
    let clientID: String
    let identity: OpenAIIdentity

    var label: String { identity.email ?? "ChatGPT · \(clientID.suffix(8))" }
}

struct ChatGPTCredentials: Codable {
    let clientID: String
    let accessToken: String
    let refreshToken: String
    let expiresAt: Date
    let scope: String
}

struct ChatGPTAccounts: Codable {
    var registered: [ChatGPTAccount] = []
    var credentials: ChatGPTCredentials?

    var current: ChatGPTAccount? {
        registered.first { $0.clientID == credentials?.clientID }
    }

    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "io.github.falbue.igpt.siwc",
        kSecAttrAccount as String: "accounts"
    ]

    static func load() throws -> Self {
        var query = Self.query
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return Self() }
        guard status == errSecSuccess else { throw AuthIssue.keychain(status) }
        guard let data = item as? Data else { throw AuthIssue.keychain(errSecDecode) }
        return try JSONDecoder().decode(Self.self, from: data)
    }

    func save() throws {
        let data = try JSONEncoder().encode(self)
        let update = [kSecValueData as String: data]
        var status = SecItemUpdate(Self.query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var item = Self.query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw AuthIssue.keychain(status) }
    }
}

@MainActor
final class ChatGPTAuth {
    let sessions = ChatSessions()
    private static let issuer = "https://auth.openai.com"
    private static let resource = "https://api.openai.com/v1"
    private static let registrationClient = "dynamic_agent_client"
    private static let pendingKey = "siwc.pendingClient"
    private static let planScope = "chatgpt.tokens.use.direct"
    private static let scopes = "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct"

    private let http = URLSession(configuration: .ephemeral, delegate: NoRedirects(), delegateQueue: nil)
    private var renewal: (clientID: String, task: Task<ChatGPTCredentials, Error>)?

    private struct TokenResponse: Decodable {
        let id_token: String?
        let access_token: String
        let refresh_token: String
        let expires_in: TimeInterval
        let scope: String?
        let token_type: String

        func credentials(clientID: String, previousScope: String? = nil) throws -> ChatGPTCredentials {
            guard token_type.caseInsensitiveCompare("Bearer") == .orderedSame,
                  !access_token.isEmpty, !refresh_token.isEmpty, expires_in > 0 else { throw AuthIssue.server }
            let granted = scope ?? previousScope ?? ""
            return ChatGPTCredentials(clientID: clientID, accessToken: access_token, refreshToken: refresh_token,
                                      expiresAt: Date().addingTimeInterval(expires_in), scope: granted)
        }
    }

    func signIn(window: UIWindow, account: ChatGPTAccount?) async throws -> (ChatGPTAccount, ChatGPTCredentials) {
        let state = try random()
        let nonce = try random()
        let verifier = try random()
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
        let defaults = UserDefaults.standard
        let hostKey = "siwc.hostID"
        let host = defaults.string(forKey: hostKey) ?? "urn:uuid:\(UUID().uuidString.lowercased())"
        defaults.set(host, forKey: hostKey)

        let client = account?.clientID ?? defaults.string(forKey: Self.pendingKey) ?? Self.registrationClient
        var redirectURI = ""
        let result = try await LoopbackSignIn(window: window).authorize(state: state) { redirect in
            redirectURI = redirect
            var fields = [
                "client_id": client, "response_type": "code", "redirect_uri": redirect, "scope": Self.scopes,
                "resource": Self.resource, "ext_agent_host_id": host, "state": state, "nonce": nonce,
                "code_challenge": challenge, "code_challenge_method": "S256"
            ]
            if client == Self.registrationClient { fields["agent_name_hint"] = "igpt" }
            if let email = account?.identity.email { fields["login_hint"] = email }
            var url = URLComponents(string: Self.issuer + "/api/accounts/authorize")!
            url.queryItems = fields.map { URLQueryItem(name: $0.key, value: $0.value) }
            url.percentEncodedQuery = url.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
            return url.url!
        }
        if let error = result["error"] {
            throw error == "access_denied" ? AuthIssue.permission : AuthIssue.server
        }

        let clientID = result["client_id"] ?? client
        guard !clientID.isEmpty, clientID != Self.registrationClient,
              client == Self.registrationClient || client == clientID,
              let code = result["code"], !code.isEmpty, !redirectURI.isEmpty else { throw AuthIssue.callback }
        if account == nil { defaults.set(clientID, forKey: Self.pendingKey) }

        let tokens = try await token([
            "grant_type": "authorization_code", "client_id": clientID, "code": code,
            "code_verifier": verifier, "redirect_uri": redirectURI, "resource": Self.resource
        ])
        guard let idToken = tokens.id_token else { throw AuthIssue.identity }
        let jwks = try await get(Self.issuer + "/.well-known/jwks.json")
        let identity: OpenAIIdentity
        do {
            identity = try OpenAIIdentity.verify(idToken, jwks: jwks, clientID: clientID, nonce: nonce)
        } catch {
            throw AuthIssue.identity
        }
        guard account == nil || account?.identity.subject == identity.subject else { throw AuthIssue.identity }
        return (ChatGPTAccount(clientID: clientID, identity: identity), try tokens.credentials(clientID: clientID))
    }

    func registrationSaved(for account: ChatGPTAccount) {
        let defaults = UserDefaults.standard
        if defaults.string(forKey: Self.pendingKey) == account.clientID {
            defaults.removeObject(forKey: Self.pendingKey)
        }
    }

    func freshCredentials(for clientID: String) async throws -> ChatGPTCredentials {
        let saved = try ChatGPTAccounts.load()
        guard let credentials = saved.credentials, saved.current?.clientID == clientID else {
            throw AuthIssue.invalidGrant
        }
        if credentials.expiresAt.timeIntervalSinceNow > 30 { return credentials }
        if let renewal {
            guard renewal.clientID == clientID else { throw AuthIssue.invalidGrant }
            return try await renewal.task.value
        }

        let task = Task { try await self.renew(credentials) }
        renewal = (clientID, task)
        defer { renewal = nil }
        return try await task.value
    }

    private func renew(_ credentials: ChatGPTCredentials) async throws -> ChatGPTCredentials {
        let replacement: ChatGPTCredentials
        do {
            replacement = try await refresh(credentials)
        } catch AuthIssue.invalidGrant {
            try saveRenewal(nil, replacing: credentials)
            throw AuthIssue.invalidGrant
        }
        try saveRenewal(replacement, replacing: credentials)
        return replacement
    }

    private func saveRenewal(_ replacement: ChatGPTCredentials?, replacing previous: ChatGPTCredentials) throws {
        var saved = try ChatGPTAccounts.load()
        guard saved.credentials?.clientID == previous.clientID,
              saved.credentials?.refreshToken == previous.refreshToken else {
            throw AuthIssue.invalidGrant
        }
        saved.credentials = replacement
        try saved.save()
    }

    private func refresh(_ credentials: ChatGPTCredentials) async throws -> ChatGPTCredentials {
        let tokens = try await token([
            "grant_type": "refresh_token", "client_id": credentials.clientID,
            "refresh_token": credentials.refreshToken, "resource": Self.resource
        ])
        return try tokens.credentials(clientID: credentials.clientID, previousScope: credentials.scope)
    }

    func allowsPlan(_ credentials: ChatGPTCredentials) -> Bool {
        let scopes = credentials.scope.split(separator: " ")
        return scopes.contains(Substring(Self.planScope)) && scopes.contains("resource.invoke")
    }

    func models(for credentials: ChatGPTCredentials) async throws -> [ChatModel] {
        guard allowsPlan(credentials) else { throw AuthIssue.permission }
        let data = try await get(Self.resource + "/models", token: credentials.accessToken)
        struct ModelCatalog: Decodable { let models: [ChatModel] }
        return try JSONDecoder().decode(ModelCatalog.self, from: data).models
            .filter { $0.visibility == "list" && !$0.slug.isEmpty }
    }

    func stream(
        model: String, effort: ChatReasoningEffort?, messages: [ChatMessage], clientID: String,
        instructions: String?, onDelta: @MainActor (String) -> Void
    ) async throws -> String {
        let credentials = try await freshCredentials(for: clientID)
        try Task.checkCancellation()
        guard allowsPlan(credentials) else { throw AuthIssue.permission }
        var request = URLRequest(url: URL(string: Self.resource + "/responses")!, timeoutInterval: 90)
        request.httpMethod = "POST"
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue("Bearer " + credentials.accessToken, forHTTPHeaderField: "Authorization")
        let context = ChatPreferences.compactContext ? 6 : nil
        return try await Self.readResponse(request, http: http, model: model, effort: effort,
                                           messages: messages, previousTurns: context, instructions: instructions, onDelta: onDelta)
    }

    nonisolated private static func readResponse(
        _ base: URLRequest, http: URLSession, model: String, effort: ChatReasoningEffort?,
        messages: [ChatMessage], previousTurns: Int?, instructions: String?,
        onDelta: @MainActor (String) -> Void
    ) async throws -> String {
        var request = base
        request.httpBody = try JSONEncoder().encode(ChatResponseRequest(
            model: model, effort: effort, messages: messages, previousTurns: previousTurns, instructions: instructions
        ))
        try Task.checkCancellation()

        do {
            let (bytes, response) = try await http.bytes(for: request)
            defer { bytes.task.cancel() }
            guard let httpResponse = response as? HTTPURLResponse else { throw AuthIssue.network }
            let requestID = httpResponse.value(forHTTPHeaderField: "x-request-id")
            let status = httpResponse.statusCode
            let decoder = JSONDecoder()
            guard status == 200 else {
                struct Failure: Decodable { let error: ChatResponseEvent.Failure? }
                var body = Data()
                for try await byte in bytes {
                    if body.count >= 32 * 1024 { break }
                    body.append(byte)
                }
                let code = (try? decoder.decode(Failure.self, from: body))?.error?.code
                let issue = ChatResponseIssue.decode(code: code, status: status)
                throw ChatServiceFailure(issue: issue, requestID: requestID, status: status)
            }
            // The OpenAI direct route can omit Content-Type while still sending valid SSE.
            guard ChatEventStream.accepts(contentType: httpResponse.value(forHTTPHeaderField: "Content-Type")) else {
                throw ChatServiceFailure(issue: ChatResponseIssue.invalidStream, requestID: requestID, status: status)
            }

            var events = ChatEventStream()
            var deltaText = ""
            for try await byte in bytes {
                guard let payload = try events.consume(byte), payload != Data("[DONE]".utf8) else { continue }
                try Task.checkCancellation()
                guard let event = try? decoder.decode(ChatResponseEvent.self, from: payload) else {
                    throw ChatServiceFailure(issue: ChatResponseIssue.malformedEvent, requestID: requestID, status: status)
                }
                switch event.type {
                case "response.output_text.delta", "response.refusal.delta":
                    if let delta = event.delta {
                        deltaText.append(delta)
                        await onDelta(delta)
                    }
                case "response.completed":
                    let final = event.response?.text ?? ""
                    let text = final.isEmpty ? deltaText : final
                    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                        throw ChatResponseIssue.empty
                    }
                    return text
                case "error", "response.failed":
                    throw ChatServiceFailure(issue: ChatResponseIssue.decode(code: event.failureCode),
                                             requestID: requestID, status: status)
                case "response.incomplete":
                    let issue = event.failureCode.map { ChatResponseIssue.decode(code: $0) }
                        ?? ChatResponseIssue.interrupted
                    throw ChatServiceFailure(issue: issue, requestID: requestID, status: status)
                default:
                    continue
                }
            }
            try Task.checkCancellation()
            throw ChatServiceFailure(issue: ChatResponseIssue.interrupted, requestID: requestID, status: status)
        } catch is URLError {
            try Task.checkCancellation()
            throw AuthIssue.network
        }
    }

    func revoke(_ credentials: ChatGPTCredentials) async -> Bool {
        let fields = ["token": credentials.refreshToken, "token_type_hint": "refresh_token",
                      "client_id": credentials.clientID]
        let url = Self.issuer + "/api/accounts/oauth/revoke"
        for attempt in 0..<2 {
            if let result = try? await send(url, form: fields) {
                if result.1 == 200 { return true }
                if result.1 < 500 { return false }
            }
            if attempt == 0 { try? await Task.sleep(nanoseconds: 1_000_000_000) }
        }
        return false
    }

    private func token(_ fields: [String: String]) async throws -> TokenResponse {
        let (data, status) = try await send(Self.issuer + "/api/accounts/oauth/token", form: fields)
        if status == 200 { return try JSONDecoder().decode(TokenResponse.self, from: data) }
        struct ResponseError: Decodable { let error: String }
        if (try? JSONDecoder().decode(ResponseError.self, from: data).error) == "invalid_grant" {
            throw AuthIssue.invalidGrant
        }
        throw AuthIssue.server
    }

    private func get(_ url: String, token: String? = nil) async throws -> Data {
        let (data, status) = try await send(url, token: token)
        if status == 401 { throw AuthIssue.invalidGrant }
        if status == 403 { throw AuthIssue.permission }
        guard status == 200 else { throw AuthIssue.server }
        return data
    }

    private func send(_ url: String, form: [String: String]? = nil, token: String? = nil) async throws -> (Data, Int) {
        var request = URLRequest(url: URL(string: url)!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        if let form {
            var body = URLComponents()
            body.queryItems = form.map { URLQueryItem(name: $0.key, value: $0.value) }
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data((body.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B").utf8)
        }
        do {
            let (data, response) = try await http.data(for: request)
            guard let status = (response as? HTTPURLResponse)?.statusCode else { throw AuthIssue.network }
            return (data, status)
        } catch {
            throw AuthIssue.network
        }
    }

    private func random() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        guard status == errSecSuccess else { throw AuthIssue.server }
        return Data(bytes).base64URL
    }
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
