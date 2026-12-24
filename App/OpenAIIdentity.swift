import Foundation
import Security

struct OpenAIIdentity: Codable {
    let subject: String
    let email: String?

    private struct Header: Decodable {
        let alg: String
        let kid: String
    }

    private struct KeySet: Decodable {
        struct Key: Decodable {
            let kid: String
            let kty: String
            let alg: String
            let n: String
            let e: String
        }
        let keys: [Key]
    }

    struct CodexAccount: Decodable {
        let chatgpt_account_id: String?
        let chatgpt_account_is_fedramp: Bool?
    }

    private struct Claims: Decodable {
        let iss: String
        let aud: Audience
        let azp: String?
        let sub: String
        let exp: TimeInterval
        let nonce: String?
        let email: String?
    }

    private struct CodexClaims: Decodable {
        let account: CodexAccount?

        enum CodingKeys: String, CodingKey {
            case account = "https://api.openai.com/auth"
        }
    }

    private struct Audience: Decodable {
        let values: [String]

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let value = try? container.decode(String.self) {
                values = [value]
            } else {
                values = try container.decode([String].self)
            }
        }
    }

    static func verify(_ token: String, jwks: Data, clientID: String, nonce: String) throws -> Self {
        let (claims, _) = try verifiedClaims(token, jwks: jwks, clientID: clientID)
        guard claims.nonce == nonce else { throw AuthIssue.identity }
        return Self(subject: claims.sub, email: claims.email)
    }

    static func verifyCodexAccount(_ token: String, jwks: Data, clientID: String) throws -> String {
        let (_, payload) = try verifiedClaims(token, jwks: jwks, clientID: clientID)
        let metadata = try JSONDecoder().decode(CodexClaims.self, from: payload)
        guard let account = metadata.account, account.chatgpt_account_is_fedramp != true,
              let id = account.chatgpt_account_id, !id.isEmpty,
              id.utf8.allSatisfy({ (33...126).contains($0) }) else { throw AuthIssue.identity }
        return id
    }

    private static func verifiedClaims(_ token: String, jwks: Data, clientID: String) throws -> (Claims, Data) {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3,
              let headerData = Data(base64URL: String(parts[0])),
              let claimsData = Data(base64URL: String(parts[1])),
              let signature = Data(base64URL: String(parts[2])) else { throw AuthIssue.identity }

        let decoder = JSONDecoder()
        let header = try decoder.decode(Header.self, from: headerData)
        let keys = try decoder.decode(KeySet.self, from: jwks).keys
        guard header.alg == "RS256",
              let key = keys.first(where: { $0.kid == header.kid && $0.kty == "RSA" && $0.alg == header.alg }),
              let modulus = Data(base64URL: key.n), let exponent = Data(base64URL: key.e),
              modulus.count >= 256, !exponent.isEmpty else { throw AuthIssue.identity }

        // Security accepts an RSA public key as a PKCS#1 DER sequence of modulus and exponent.
        let encodedKey = der(0x30, integer(modulus) + integer(exponent))
        let attributes = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass as String: kSecAttrKeyClassPublic
        ] as CFDictionary
        let message = Data("\(parts[0]).\(parts[1])".utf8)
        guard let publicKey = SecKeyCreateWithData(encodedKey as CFData, attributes, nil),
              SecKeyVerifySignature(publicKey, .rsaSignatureMessagePKCS1v15SHA256,
                                    message as CFData, signature as CFData, nil) else { throw AuthIssue.identity }

        let claims = try decoder.decode(Claims.self, from: claimsData)
        guard claims.iss == "https://auth.openai.com", claims.aud.values.contains(clientID),
              (claims.azp == nil || claims.azp == clientID),
              (claims.aud.values.count == 1 || claims.azp == clientID), !claims.sub.isEmpty,
              claims.exp > Date().timeIntervalSince1970 else { throw AuthIssue.identity }
        return (claims, claimsData)
    }

    private static func integer(_ data: Data) -> Data {
        let magnitude = Data(data.drop(while: { $0 == 0 }))
        let prefix: [UInt8] = (magnitude.first ?? 0) >= 128 || magnitude.isEmpty ? [0] : []
        return der(0x02, Data(prefix) + magnitude)
    }

    private static func der(_ tag: UInt8, _ body: Data) -> Data {
        var length = body.count
        if length < 128 { return Data([tag, UInt8(length)]) + body }

        var bytes = [UInt8]()
        while length > 0 {
            bytes.insert(UInt8(length & 255), at: 0)
            length >>= 8
        }
        return Data([tag, 0x80 | UInt8(bytes.count)] + bytes) + body
    }
}

extension Data {
    init?(base64URL value: String) {
        let base64 = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let padding = (4 - base64.utf8.count % 4) % 4
        self.init(base64Encoded: base64 + String(repeating: "=", count: padding))
    }

    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}
