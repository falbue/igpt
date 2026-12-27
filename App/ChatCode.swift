import Foundation

enum ChatCode {
    enum Token { case comment, string, number, keyword, type, tag }

    private static let words = Set("""
    actor alias and as async await break case catch class const continue def default defer delete do elif else
    end enum except export extends extension false final finally for from func function guard if implements import
    in init interface internal is lambda let local match mut mutating namespace new nil nonisolated not null of
    open operator or override package pass private protected protocol public raise repeat return self static
    struct super switch this throw throws trait true try type typealias typeof undefined var void where while
    yield fn pub use mod impl move ref select insert into update set values create table join on by order
    group having limit distinct with left right inner outer union drop alter int float double bool char string
    """.split(whereSeparator: { $0.isWhitespace }).map(String.init))

    private static let slash = pattern(#"//[^\n]*|/\*[\s\S]*?\*/"#)
    private static let hash = pattern(##"#[^\n]*"##)
    private static let sql = pattern(#"--[^\n]*|/\*[\s\S]*?\*/"#)
    private static let markup = pattern(#"<!--[\s\S]*?-->|</?[\w:-]+"#)

    private static func pattern(_ comments: String) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: comments + #"|"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*'|`[^`\n]*`|\b(?:0x[\da-fA-F]+|\d+(?:\.\d+)?)\b|\b[A-Za-z_][A-Za-z_0-9]*\b"#)
    }

    static func highlight(_ code: String, language: String?, apply: (Token, NSRange) -> Void) {
        guard code.utf8.count <= 48 * 1024 else { return }
        let expression: NSRegularExpression?
        switch language?.lowercased().split(separator: " ").first {
        case "py", "python", "ruby", "rb", "sh", "shell", "bash", "zsh", "yaml", "yml", "toml": expression = hash
        case "sql", "lua": expression = sql
        case "html", "xml", "svg": expression = markup
        default: expression = slash
        }
        let text = code as NSString
        for match in expression?.matches(in: code, range: NSRange(location: 0, length: text.length)) ?? [] {
            let value = text.substring(with: match.range)
            guard let first = value.first else { continue }
            let token: Token
            if first == "#" || first == "/" || value.hasPrefix("--") || value.hasPrefix("<!--") { token = .comment }
            else if first == "<" { token = .tag }
            else if first == "\"" || first == "'" || first == "`" { token = .string }
            else if first.isNumber { token = .number }
            else if words.contains(value.lowercased()) { token = .keyword }
            else if first.isUppercase { token = .type }
            else { continue }
            apply(token, match.range)
        }
    }
}
