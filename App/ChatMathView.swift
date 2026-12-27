import UIKit
import SwiftMath

@MainActor
enum ChatMathView {
    private static func label(_ formula: String, size: CGFloat, inline: Bool) -> MTMathUILabel? {
        guard !formula.isEmpty, formula.utf8.count <= 4096 else { return nil }
        var depth = 0
        for character in formula {
            if character == "{" { depth += 1 }
            if character == "}" { depth -= 1 }
            if abs(depth) > 40 { return nil }
        }
        let label = MTMathUILabel(frame: .zero)
        label.displayErrorInline = false
        label.labelMode = inline ? .text : .display
        label.fontSize = size
        label.textColor = .label
        label.backgroundColor = .clear
        label.latex = formula
        guard label.error == nil else { return nil }
        let measured = label.intrinsicContentSize
        guard (0.1...5000).contains(measured.width), (0.1...1000).contains(measured.height) else { return nil }
        label.frame.size = CGSize(width: ceil(measured.width) + 4, height: ceil(measured.height) + 4)
        label.isAccessibilityElement = true
        label.accessibilityLabel = formula
        return label
    }

    static func block(_ formula: String) -> UIView? {
        guard let label = label(formula, size: ChatPreferences.bodyFont().pointSize + 2, inline: false) else { return nil }
        let scroll = UIScrollView()
        scroll.addSubview(label)
        scroll.contentSize = label.frame.size
        scroll.heightAnchor.constraint(equalToConstant: label.frame.height).isActive = true
        return scroll
    }

    static func inline(_ formula: String, font: UIFont) -> NSAttributedString? {
        guard let label = label(formula, size: font.pointSize, inline: true),
              label.frame.width < 1400, label.frame.height < 260 else { return nil }
        label.layoutIfNeeded()
        let attachment = NSTextAttachment()
        attachment.image = UIGraphicsImageRenderer(size: label.frame.size).image { label.layer.render(in: $0.cgContext) }
        let scale = min(1, (UIScreen.main.bounds.width - 80) / label.frame.width)
        let height = label.frame.height * scale
        attachment.bounds = CGRect(x: 0, y: (font.xHeight - height) / 2, width: label.frame.width * scale, height: height)
        return NSAttributedString(attachment: attachment)
    }
}
