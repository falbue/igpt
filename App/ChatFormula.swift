import Foundation

enum ChatFormula {
    static let marker = "igpt-math:"
    // Protect code spans and fenced blocks before CommonMark consumes LaTeX escapes.
    private static let expression = try? NSRegularExpression(pattern:
        #"(?m)^ {0,3}(\x60{3,}|~{3,})[^\n]*(?:\n[\s\S]*?(?:^ {0,3}\1[ \t]*$|\z)|\z)|(\x60+)[^\n]*?\2|(?<!\\)(?:\$\$([\s\S]{1,4096}?)\$\$|\\\[([\s\S]{1,4096}?)\\\]|\\\(([^\n]{1,1024}?)\\\)|\$(?![\s$])([^\n$]{1,1024}?)(?<![\s\\])\$(?!\d))"#)

    static func prepare(_ source: String) -> String {
        guard source.contains("$") || source.contains("\\(") || source.contains("\\["),
              let expression else { return source }
        let text = source as NSString
        let result = NSMutableString(string: source)
        let matches = expression.matches(in: source, range: NSRange(location: 0, length: text.length))
        for match in matches.reversed() {
            guard let group = (3...6).first(where: { match.range(at: $0).location != NSNotFound }) else { continue }
            let formula = text.substring(with: match.range(at: group)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !formula.isEmpty, !formula.contains("\u{60}") else { continue }
            let replacement = group <= 4 ? "\n\n~~~math\n" + formula + "\n~~~\n\n"
                : "\u{60}" + marker + Data(formula.utf8).base64EncodedString() + "\u{60}"
            result.replaceCharacters(in: match.range, with: replacement)
        }
        return result as String
    }

    static func decode(_ code: String) -> String? {
        guard code.hasPrefix(marker), code.utf8.count < 8192,
              let data = Data(base64Encoded: String(code.dropFirst(marker.count))) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
