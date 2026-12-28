import Foundation

enum AuthIssue: Error { case permission, invalidGrant }

@main
struct LinkChecks {
    static func main() throws {
        for unsafe in ["javascript:alert(1)", "data:text/html,test", "file:///tmp/x", "igpt://new",
                       "https://", "https://a@b", "https://a b", "https://a\nb", "mailto:a@b%0D%0Acc:x@y"] {
            precondition(ChatLinks.url(unsafe) == nil)
        }
        let raw = "https://example.org/тест 1?q=a%20b&x=2#top"
        let url = ChatLinks.url(raw)!
        precondition(url.absoluteString == "https://example.org/%D1%82%D0%B5%D1%81%D1%82%201?q=a%20b&x=2#top")
        precondition(ChatLinks.url(url.absoluteString) == url)
        precondition(ChatLinks.url("//example.org/test")?.scheme == "https")
        precondition(ChatLinks.url("www.example.org/page")?.absoluteString == "https://www.example.org/page")
        precondition(ChatLinks.url("mailto:a@b.com")?.scheme == "mailto")
        precondition(ChatLinks.anchorURL(#"<a class="source" href='https://example.org?a=1&amp;b=2'>"#)?.query == "a=1&b=2")
        precondition(ChatLinks.anchorURL(#"<a data-href="https://bad.example">"#) == nil)
        precondition(ChatLinks.emptyLabel(" \n ", destination: raw) == raw)
        precondition(ChatLinks.emptyLabel("Источник", destination: raw) == nil)

        func event(_ json: String) throws -> ChatResponseEvent {
            try JSONDecoder().decode(ChatResponseEvent.self, from: Data(json.utf8))
        }
        let annotation = try event(#"{"type":"response.output_text.annotation.added","annotation":{"type":"url_citation","url":"https://example.org/a"}}"#)
        let complete = try event(#"{"type":"response.completed","response":{"output":[{"content":[{"type":"output_text","text":"Ответ","annotations":[{"type":"url_citation","url":"https://example.org/a"},{"type":"url_citation","url":"https://example.org/b"},{"type":"url_citation","url":"file:///tmp/x"},{"type":"file_citation"}]}]}]}}"#)
        let text = complete.displayText(deltas: "old", streamed: [annotation.annotation!])
        precondition(text == "Ответ\n\n<https://example.org/a>\n\n<https://example.org/b>")
        let onlyStream = try event(#"{"type":"response.completed"}"#)
        precondition(onlyStream.displayText(deltas: "Ответ", streamed: [annotation.annotation!]) == "Ответ\n\n<https://example.org/a>")
        let existing = "[A](https://example.org/a)"
        precondition(onlyStream.displayText(deltas: existing, streamed: [annotation.annotation!]) == existing)

        let data = Data([0xff, 0xd8, 0xff, 0xd9])
        let photo = ChatAttachment(name: "pic.jpg", kind: .image, data: data)
        let message = ChatMessage(role: .user, text: "", attachments: [photo, photo])
        let saved = try JSONDecoder().decode(ChatMessage.self, from: JSONEncoder().encode(message))
        precondition(saved.supportedAttachments == [photo, photo])
        print("OK: URL safety, encoding, anchors, empty labels, citations, duplicate links, photo attachments")
    }
}
