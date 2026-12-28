import Foundation
#if canImport(UIKit)
import UIKit
import CoreText
#endif

enum ChatExport: String, CaseIterable {
    case md, pdf, txt

    func transcript(_ chat: ChatRecord, title: String) -> String {
        var sections = [self == .md ? "# " + title : title]
        for message in chat.messages {
            var heading = message.role == .user ? "Вы".igpt : "ChatGPT"
            if message.interrupted { heading += " (ответ прерван)".igpt }
            if self == .md { heading = "## " + heading }
            var parts = [heading, message.text]
            for file in message.supportedAttachments { parts.append("Вложение: ".igpt + file.name) }
            sections.append(parts.filter { !$0.isEmpty }.joined(separator: "\n\n"))
        }
        return sections.joined(separator: "\n\n") + "\n"
    }

    #if canImport(UIKit)
    func write(_ chat: ChatRecord, title: String, to url: URL) throws {
        let text = transcript(chat, title: title)
        guard self == .pdf else {
            try Data(text.utf8).write(to: url, options: [.atomic, .completeFileProtection])
            return
        }
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let path = CGPath(rect: page.insetBy(dx: 40, dy: 42), transform: nil)
        let document = NSAttributedString(string: text, attributes: [.font: UIFont.systemFont(ofSize: 12)])
        let framesetter = CTFramesetterCreateWithAttributedString(document)
        var offset = 0
        try UIGraphicsPDFRenderer(bounds: page).writePDF(to: url) { context in
            while offset < document.length {
                context.beginPage()
                let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: offset, length: 0), path, nil)
                let length = CTFrameGetVisibleStringRange(frame).length
                guard length > 0 else { break }
                let cg = context.cgContext
                cg.saveGState()
                cg.textMatrix = .identity
                cg.translateBy(x: 0, y: page.height)
                cg.scaleBy(x: 1, y: -1)
                CTFrameDraw(frame, cg)
                cg.restoreGState()
                offset += length
            }
        }
        guard offset == document.length else { throw CocoaError(.fileWriteUnknown) }
    }
    #endif
}
