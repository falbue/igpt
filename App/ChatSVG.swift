import Foundation
import Markdown
#if canImport(FoundationXML)
import FoundationXML
#endif

// Only standalone, complete documents qualify. Don't parse partial streaming deltas.
enum ChatSVG {
    static func blocks(_ source: String) -> [Markup] {
        if let xml = document(source) { return [CodeBlock(language: "svg", xml)] }
        let source = ChatFormula.prepare(source)
        let parsed = Document(parsing: source)
        guard source.contains("</svg>") else { return Array(parsed.children) }
        // CommonMark treats a single-line SVG between paragraphs as inline HTML.
        // Keep the original XML, including entity escapes and text inside the tags.
        let lines = source.split(omittingEmptySubsequences: false, whereSeparator: { $0.isNewline })
        return parsed.children.map { block -> Markup in
            guard block is Paragraph, let range = block.range,
                  range.lowerBound.line == range.upperBound.line,
                  lines.indices.contains(range.lowerBound.line - 1),
                  let xml = document(String(lines[range.lowerBound.line - 1])) else { return block }
            return CodeBlock(language: "svg", xml)
        }
    }

    static func document(_ text: String) -> String? {
        guard text.utf8.count <= 256 * 1024, text.contains("</svg>") else { return nil }
        let xml = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard xml.hasSuffix("</svg>"), !xml.dropLast(6).contains("</svg>"),
              xml.hasPrefix("<svg") || xml.hasPrefix("<?xml") || xml.hasPrefix("<!--") else { return nil }
        return xml
    }

    static func validated(_ xml: String) -> Data? {
        guard let source = document(xml), !source.contains("<!DOCTYPE"), !source.contains("<!ENTITY"),
              !source.utf8.contains(0) else { return nil }
        let data = Data(source.utf8)
        let parser = XMLParser(data: data)
        let limits = Limits()
        parser.delegate = limits
        parser.shouldResolveExternalEntities = false
        guard parser.parse(), parser.parserError == nil, limits.valid, limits.depth == 0,
              limits.elements > 1 else { return nil }
        return data
    }

    private final class Limits: NSObject, XMLParserDelegate {
        var elements = 0
        var depth = 0
        var valid = true

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String]) {
            elements += 1
            depth += 1
            let name = elementName.split(separator: ":").last?.lowercased() ?? ""
            let blocked = ["script", "foreignobject", "image", "use", "pattern", "filter", "iframe"]
            if elements > 1500 || depth > 32 || (depth == 1 && elementName != "svg")
                || blocked.contains(name) || attributes.keys.contains(where: {
                    $0.lowercased().hasPrefix("on") || $0.lowercased().hasSuffix("href")
                }) {
                valid = false
                parser.abortParsing()
            }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                    qualifiedName: String?) {
            depth -= 1
        }
    }
}
