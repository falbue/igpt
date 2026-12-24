import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct CodexDeviceSignIn {
    static let confirmationURL = URL(string: "https://auth.openai.com/codex/device")!
    private static let issuer = URL(string: "https://auth.openai.com")!
    let session: URLSession
    let clientID: String

    struct Code: Decodable {
        let device_auth_id: String
        let user_code: String
        let interval: UInt64

        private enum CodingKeys: String, CodingKey { case device_auth_id, user_code, usercode, interval }

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            device_auth_id = try fields.decode(String.self, forKey: .device_auth_id)
            if let code = try fields.decodeIfPresent(String.self, forKey: .user_code) {
                user_code = code
            } else {
                user_code = try fields.decode(String.self, forKey: .usercode)
            }
            let seconds = try fields.decodeIfPresent(String.self, forKey: .interval)
            let parsed = seconds.flatMap { UInt64($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            guard !device_auth_id.isEmpty, !user_code.isEmpty, user_code.utf8.count <= 64,
                  user_code.utf8.allSatisfy({ (33...126).contains($0) }),
                  seconds == nil || parsed != nil else { throw Failure(code: "CODEX_DEVICE_RESPONSE") }
            interval = max(5, min(parsed ?? 5, 900))
        }
    }

    private struct Authorization: Decodable {
        let authorization_code: String
        let code_verifier: String
    }

    struct Tokens: Decodable {
        let access_token: String
        let id_token: String
    }

    struct Failure: Error {
        let code: String
    }

    func requestCode() async throws -> Code {
        let (data, status) = try await postJSON("usercode", fields: ["client_id": clientID])
        guard status == 200 else { throw Failure(code: "CODEX_DEVICE_START_HTTP_\(status)") }
        return try decode(Code.self, from: data, failure: "CODEX_DEVICE_RESPONSE")
    }

    func complete(_ code: Code, expires: TimeInterval) async throws -> Tokens {
        let authorization = try await poll(code, expires: expires)
        var form = URLComponents()
        form.queryItems = [
            URLQueryItem(name: "grant_type", value: "authorization_code"),
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "code", value: authorization.authorization_code),
            URLQueryItem(name: "code_verifier", value: authorization.code_verifier),
            URLQueryItem(name: "redirect_uri", value: Self.issuer.appendingPathComponent("deviceauth/callback").absoluteString)
        ]
        let body = form.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B") ?? ""
        var request = URLRequest(url: Self.issuer.appendingPathComponent("oauth/token"), timeoutInterval: 12)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(body.utf8)
        let (data, status) = try await send(request)
        guard status == 200 else { throw Failure(code: "CODEX_DEVICE_EXCHANGE_HTTP_\(status)") }
        return try decode(Tokens.self, from: data, failure: "CODEX_DEVICE_TOKEN_RESPONSE")
    }

    func fetchJWKS() async throws -> Data {
        let (data, status) = try await send(URLRequest(url: Self.issuer.appendingPathComponent(".well-known/jwks.json"),
                                                      timeoutInterval: 12))
        guard status == 200 else { throw Failure(code: "CODEX_DEVICE_KEYS_HTTP_\(status)") }
        return data
    }

    private func poll(_ code: Code, expires: TimeInterval) async throws -> Authorization {
        while ProcessInfo.processInfo.systemUptime < expires {
            try Task.checkCancellation()
            let (data, status) = try await postJSON("token", fields: [
                "device_auth_id": code.device_auth_id, "user_code": code.user_code
            ])
            if status == 200 { return try decode(Authorization.self, from: data, failure: "CODEX_DEVICE_POLL_RESPONSE") }
            guard status == 403 || status == 404 else { throw Failure(code: "CODEX_DEVICE_POLL_HTTP_\(status)") }
            let wait = min(Double(code.interval), expires - ProcessInfo.processInfo.systemUptime)
            if wait > 0 { try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
        }
        throw Failure(code: "CODEX_DEVICE_EXPIRED")
    }

    private func postJSON(_ path: String, fields: [String: String]) async throws -> (Data, Int) {
        let url = Self.issuer.appendingPathComponent("api/accounts/deviceauth").appendingPathComponent(path)
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(fields)
        return try await send(request)
    }

    private func send(_ request: URLRequest) async throws -> (Data, Int) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw Failure(code: "CODEX_DEVICE_HTTP_RESPONSE") }
        return (data, http.statusCode)
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data, failure: String) throws -> T {
        guard let decoded = try? JSONDecoder().decode(type, from: data) else { throw Failure(code: failure) }
        return decoded
    }
}
