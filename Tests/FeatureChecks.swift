import Foundation

@main
struct FeatureChecks {
    static func main() throws {
        for source in [#"$x^2$"#, #"\(x^2\)"#] {
            let code = ChatFormula.prepare(source)
            precondition(code.first == "\u{60}" && ChatFormula.decode(String(code.dropFirst().dropLast())) == "x^2")
        }
        for source in [#"$$\sqrt{x}$$"#, #"\[\sqrt{x}\]"#] {
            precondition(ChatFormula.prepare(source).contains("~~~math\n\\sqrt{x}\n~~~"))
        }
        for text in ["~~~swift\n$x$\n~~~", "\u{60}$x$\u{60}", #"\$5 и $10"#, "$10 и $20", "~~~\n$x$"] {
            precondition(ChatFormula.prepare(text) == text)
        }
        for route in ChatRoute.allCases { precondition(ChatRoute.parse(route.url) == route) }
        for url in ["https://new", "igpt://new?text=test", "igpt://scan/send", "igpt://send", "igpt://x@new"] {
            precondition(ChatRoute.parse(URL(string: url)!) == nil)
        }

        let inbox = ShareInbox(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: inbox.directory) }
        let file = ChatAttachment(name: "a.txt", kind: .text, data: Data("Привет".utf8))
        let draft = ChatDraft(text: "Тест", attachments: [file])
        try inbox.enqueue(draft)
        let urls = try inbox.pending()
        precondition(urls.count == 1)
        let decoded = try inbox.read(urls[0])
        precondition(decoded == draft)
        try FileManager.default.removeItem(at: urls[0])
        for invalid in [ChatDraft(), ChatDraft(text: String(repeating: "я", count: 65537)),
                        ChatDraft(attachments: Array(repeating: file, count: 5))] {
            do {
                try inbox.enqueue(invalid)
                fatalError("accepted invalid draft")
            } catch CocoaError.fileWriteOutOfSpace {}
        }
        let empty = try inbox.pending()
        precondition(empty.isEmpty)
        print("OK: LaTeX, code, prices, six routes, share queue and limits")
    }
}
