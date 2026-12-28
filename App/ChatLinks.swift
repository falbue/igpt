import Foundation

enum ChatLinks {
    private static let domain = try? NSRegularExpression(
        pattern: #"^(?:[\p{L}\d-]+\.)+[\p{L}]{2,}(?::\d+)?(?:[/?#]|$)"#)
    private static let anchor = try? NSRegularExpression(
        pattern: #"(?i)^<a(?=\s)(?:[^>"']|"[^"]*"|'[^']*')*?\shref\s*=\s*(?:"([^"]+)"|'([^']+)'|([^\s>]+))[^>]*>$"#)

    static func url(_ source: String?) -> URL? {
        guard var raw = source?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty, raw.utf8.count <= 16384, !raw.contains("\\"),
              raw.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        if raw.hasPrefix("//") { raw = "https:" + raw }
        else if domain?.firstMatch(in: raw, range: NSRange(raw.startIndex..., in: raw)) != nil {
            raw = "https://" + raw
        }
        let lower = raw.lowercased()
        if lower.hasPrefix("mailto:") {
            guard !lower.contains("%0a"), !lower.contains("%0d"), raw.dropFirst(7).contains("@") else { return nil }
            return URL(string: raw)
        }
        guard lower.hasPrefix("https://") || lower.hasPrefix("http://") else { return nil }
        let rest = raw.dropFirst(lower.hasPrefix("https://") ? 8 : 7)
        let authority = rest.prefix { !"/?#".contains($0) }
        guard !authority.isEmpty, !authority.contains("@"), !authority.contains("%"),
              !authority.contains(where: \.isWhitespace) else { return nil }

        // iOS 16 does not automatically escape spaces or Unicode in URL paths.
        let tail = String(rest.dropFirst(authority.count))
        var allowed = CharacterSet.urlQueryAllowed
        allowed.insert(charactersIn: "%#")
        guard let encoded = tail.addingPercentEncoding(withAllowedCharacters: allowed),
              let result = URL(string: String(raw.dropLast(tail.count)) + encoded),
              let host = result.host, !host.isEmpty, result.user == nil, result.password == nil else { return nil }
        return result
    }

    static func anchorURL(_ tag: String) -> URL? {
        guard tag.utf8.count <= 16384, let match = anchor?.firstMatch(in: tag, range: NSRange(tag.startIndex..., in: tag)) else { return nil }
        for i in 1...3 {
            if let range = Range(match.range(at: i), in: tag) {
                return url(String(tag[range]).replacingOccurrences(of: "&amp;", with: "&"))
            }
        }
        return nil
    }

    static func emptyLabel(_ text: String, destination: String?) -> String? {
        guard text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return destination?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
