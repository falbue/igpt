import UIKit

@MainActor
func chatMarkdown(_ source: String) -> NSAttributedString {
    let output = NSMutableAttributedString(string: "")
    let font = UIFont.preferredFont(forTextStyle: .body)
    let mono = UIFont.monospacedSystemFont(ofSize: font.pointSize, weight: .regular)
    let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)

    func append(_ text: String, asCode: Bool) {
        guard !text.isEmpty else { return }
        guard !asCode, let parsed = try? AttributedString(markdown: text, options: options) else {
            output.append(NSAttributedString(string: text, attributes: [.font: asCode ? mono : font]))
            return
        }
        for run in parsed.runs {
            let intent = run.inlinePresentationIntent ?? []
            var traits = UIFontDescriptor.SymbolicTraits()
            if intent.contains(.stronglyEmphasized) { traits.insert(.traitBold) }
            if intent.contains(.emphasized) { traits.insert(.traitItalic) }
            let styled = font.fontDescriptor.withSymbolicTraits(traits).map {
                UIFont(descriptor: $0, size: font.pointSize)
            } ?? font
            var attributes: [NSAttributedString.Key: Any] = [.font: intent.contains(.code) ? mono : styled]
            if run.link != nil { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
            if intent.contains(.strikethrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            let text = String(parsed[run.range].characters)
            output.append(NSAttributedString(string: text, attributes: attributes))
        }
    }

    var buffer = ""
    var code = false
    let lines = source.components(separatedBy: "\n")
    for (index, line) in lines.enumerated() {
        if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
            append(buffer, asCode: code)
            buffer = ""
            code.toggle()
        } else {
            buffer += line
            if index < lines.count - 1 { buffer += "\n" }
        }
    }
    append(buffer, asCode: code)
    return output.length == 0 ? NSAttributedString(string: source, attributes: [.font: font]) : output
}
