import Markdown
import UIKit

@MainActor
enum ChatMarkdown {
    private static let linkDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    static func render(_ source: String, in stack: UIStackView, previous: inout [Markup]) {
        let blocks = ChatSVG.blocks(source)
        if blocks.isEmpty {
            for view in stack.arrangedSubviews { view.removeFromSuperview() }
            stack.addArrangedSubview(plain(source, links: true))
        } else {
            var sharedCount = 0
            for (old, new) in zip(previous, blocks) {
                guard old.hasSameStructure(as: new) else { break }
                sharedCount += 1
            }
            for view in stack.arrangedSubviews.dropFirst(sharedCount) { view.removeFromSuperview() }
            for block in blocks.dropFirst(sharedCount) { appendBlock(block, to: stack) }
        }
        previous = blocks
    }

    static func plain(_ text: String, style: UIFont.TextStyle = .body, links: Bool = false) -> UITextView {
        let value = NSMutableAttributedString(string: text, attributes: [
            .font: style == .body ? ChatPreferences.bodyFont() : UIFont.preferredFont(forTextStyle: style), .foregroundColor: UIColor.label
        ])
        if links { detectLinks(in: value) }
        return textView(value)
    }

    private static func detectLinks(in value: NSMutableAttributedString) {
        let text = value.string
        guard !text.isEmpty, text.contains(".") || text.contains("://") || text.contains("@") else { return }
        linkDetector?.enumerateMatches(in: text, range: NSRange(location: 0, length: value.length)) { match, _, _ in
            guard let match, let url = ChatLinks.url(match.url?.absoluteString) else { return }
            value.addAttribute(.link, value: url, range: match.range)
        }
    }

    private static func textView(_ text: NSAttributedString) -> UITextView {
        let view = ChatLinkTextView(frame: .zero, textContainer: nil)
        view.isEditable = false
        view.isSelectable = true
        view.delegate = ChatLinkInteraction.shared
        view.linkTextAttributes = [
            .foregroundColor: UIColor.link,
            .underlineStyle: NSUnderlineStyle.single.rawValue
        ]
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.attributedText = text
        text.enumerateAttribute(.link, in: NSRange(location: 0, length: text.length)) { link, _, stop in
            if link != nil {
                view.installLinkTap()
                stop.pointee = true
            }
        }
        view.setContentCompressionResistancePriority(.required, for: .vertical)
        return view
    }

    static func stack() -> UIStackView {
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 8
        return stack
    }

    private static func appendBlocks(_ container: Markup, to target: UIStackView) {
        for node in container.children { appendBlock(node, to: target) }
    }

    private static func appendBlock(_ node: Markup, to target: UIStackView) {
        switch node {
        case let table as Markdown.Table:
            target.addArrangedSubview(tableView(table))
        case let heading as Heading:
            let style: UIFont.TextStyle = heading.level == 1 ? .title2 : heading.level == 2 ? .title3 : .headline
            let view = textView(inline(heading, font: ChatPreferences.bodyFont(style: style), traits: .traitBold))
            view.accessibilityTraits.insert(.header)
            target.addArrangedSubview(view)
        case let code as CodeBlock:
            target.addArrangedSubview(codeView(code.code, language: code.language))
        case let html as HTMLBlock:
            target.addArrangedSubview(codeView(html.rawHTML, language: nil))
        case is Paragraph:
            let links = ChatImages.links(node)
            if links.isEmpty {
                target.addArrangedSubview(textView(inline(node)))
            } else {
                let group = stack()
                group.addArrangedSubview(textView(inline(node)))
                for url in links.prefix(12) { group.addArrangedSubview(RemotePicture(url)) }
                target.addArrangedSubview(group)
            }
        case is BlockQuote:
            let quote = stack()
            appendBlocks(node, to: quote)
            target.addArrangedSubview(inset(quote, background: .secondarySystemGroupedBackground))
        case let list as OrderedList:
            appendList(list, startingAt: list.startIndex, to: target)
        case is UnorderedList:
            appendList(node, startingAt: nil, to: target)
        case is ThematicBreak:
            let rule = UIView()
            rule.backgroundColor = .separator
            rule.heightAnchor.constraint(equalToConstant: 1).isActive = true
            target.addArrangedSubview(rule)
        default:
            target.addArrangedSubview(plain(node.format(), links: true))
        }
    }

    private static func appendList(_ list: Markup, startingAt start: UInt?, to target: UIStackView) {
        let items = stack()
        items.spacing = 4
        for (index, node) in list.children.enumerated() {
            let item = node as? ListItem
            let marker = item?.checkbox.map { $0 == .checked ? "☑︎" : "☐" }
                ?? start.map { "\($0 &+ UInt(index))." } ?? "•"
            let bullet = UILabel()
            bullet.font = ChatPreferences.bodyFont()
            bullet.text = marker
            bullet.setContentHuggingPriority(.required, for: .horizontal)
            bullet.setContentCompressionResistancePriority(.required, for: .horizontal)
            let body = stack()
            appendBlocks(node, to: body)
            let row = UIStackView(arrangedSubviews: [bullet, body])
            row.alignment = .top
            row.spacing = 8
            items.addArrangedSubview(row)
        }
        target.addArrangedSubview(items)
    }

    private static func codeView(_ code: String, language: String?) -> UIView {
        let kind = language?.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if kind == "mermaid" { return ChatSVGPreview(xml: code, mermaid: true) }
        if ["math", "tex", "latex"].contains(kind),
           let formula = ChatMathView.block(code.trimmingCharacters(in: .whitespacesAndNewlines)) { return formula }
        if let xml = ChatSVG.document(code) { return ChatSVGPreview(xml: xml) }
        let body = stack()
        let caption = UILabel()
        caption.font = .preferredFont(forTextStyle: .caption1)
        caption.textColor = .secondaryLabel
        caption.text = language?.isEmpty == false ? language : "Код".igpt
        let copy = UIButton(type: .system, primaryAction: UIAction { _ in
            UIPasteboard.general.string = code
            ChatPreferences.feedback()
            UIAccessibility.post(notification: .announcement, argument: "Код скопирован".igpt)
        })
        copy.setImage(UIImage(systemName: "doc.on.doc"), for: .normal)
        copy.accessibilityLabel = "Скопировать блок кода".igpt
        copy.widthAnchor.constraint(equalToConstant: 44).isActive = true
        copy.heightAnchor.constraint(equalToConstant: 40).isActive = true
        body.addArrangedSubview(UIStackView(arrangedSubviews: [caption, copy]))
        let font = ChatPreferences.bodyFont()
        let text = NSMutableAttributedString(string: code, attributes: [
            .font: UIFont.monospacedSystemFont(ofSize: font.pointSize, weight: .regular),
            .foregroundColor: UIColor.label
        ])
        ChatCode.highlight(code, language: language) { token, range in
            let color: UIColor
            switch token {
            case .comment: color = .secondaryLabel
            case .string: color = .systemRed
            case .keyword: color = .systemPurple
            case .number: color = .systemBlue
            case .type: color = .systemIndigo
            case .tag: color = .systemTeal
            }
            text.addAttribute(.foregroundColor, value: color, range: range)
        }
        if kind.isEmpty || ["text", "plaintext", "url"].contains(kind) { detectLinks(in: text) }
        body.addArrangedSubview(textView(text))
        return inset(body, background: .secondarySystemGroupedBackground)
    }

    private static func inset(_ view: UIView, background: UIColor) -> UIView {
        let container = UIStackView(arrangedSubviews: [view])
        container.isLayoutMarginsRelativeArrangement = true
        container.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 8, leading: 10, bottom: 8, trailing: 10)
        container.backgroundColor = background
        container.layer.cornerRadius = 10
        return container
    }

    private static func tableView(_ table: Markdown.Table) -> UIView {
        let grid = stack()
        grid.spacing = 1
        grid.backgroundColor = .separator
        let rows: [Markup] = [table.head] + Array(table.body.children)
        let alignments = table.columnAlignments
        let width = max(120, UIFont.preferredFont(forTextStyle: .subheadline).pointSize * 9)
        for (rowIndex, node) in rows.enumerated() {
            let row = UIStackView()
            row.spacing = 1
            for (column, cell) in node.children.enumerated() {
                let content = textView(inline(cell, font: ChatPreferences.bodyFont(style: .subheadline),
                                              traits: rowIndex == 0 ? .traitBold : []))
                switch alignments.indices.contains(column) ? alignments[column] : nil {
                case .center?: content.textAlignment = .center
                case .right?: content.textAlignment = .right
                default: content.textAlignment = .left
                }
                if rowIndex == 0 { content.accessibilityTraits.insert(.header) }
                let box = inset(content, background: rowIndex == 0 ? .tertiarySystemFill : .systemBackground)
                box.layer.cornerRadius = 0
                box.widthAnchor.constraint(equalToConstant: width).isActive = true
                row.addArrangedSubview(box)
            }
            grid.addArrangedSubview(row)
        }

        let scroll = UIScrollView()
        scroll.backgroundColor = .secondarySystemGroupedBackground
        scroll.layer.cornerRadius = 10
        scroll.alwaysBounceHorizontal = false
        grid.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            grid.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            grid.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            grid.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            grid.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor)
        ])
        return scroll
    }

    private static func inline(_ node: Markup, font: UIFont? = nil,
                               traits: UIFontDescriptor.SymbolicTraits = []) -> NSAttributedString {
        let font = font ?? ChatPreferences.bodyFont()
        let output = NSMutableAttributedString(string: "")

        func append(_ item: Markup, traits: UIFontDescriptor.SymbolicTraits,
                    attributes: [NSAttributedString.Key: Any]) {
            var traits = traits
            var attributes = attributes
            var literal: String?
            switch item {
            case let text as Markdown.Text: literal = text.string
            case let code as InlineCode:
                if let formula = ChatFormula.decode(code.code) {
                    if let image = ChatMathView.inline(formula, font: font) {
                        output.append(image)
                        return
                    }
                    literal = formula
                } else { literal = code.code }
                attributes[.font] = UIFont.monospacedSystemFont(ofSize: font.pointSize, weight: .regular)
                attributes[.backgroundColor] = UIColor.tertiarySystemFill
            case is Strong: traits.insert(.traitBold)
            case is Emphasis: traits.insert(.traitItalic)
            case is Strikethrough: attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            case let link as Link:
                attributes[.link] = ChatLinks.url(link.destination)
                literal = ChatLinks.emptyLabel(link.plainText, destination: link.destination)
                if attributes[.link] == nil, literal == nil, let destination = link.destination,
                   !destination.isEmpty, destination != link.plainText {
                    // Unsupported destinations such as sandbox paths should still be copyable.
                    literal = link.plainText + " (" + destination + ")"
                }
            case let image as Markdown.Image:
                if attributes[.link] == nil { attributes[.link] = ChatLinks.url(image.source) }
                if image.childCount == 0 { literal = "Изображение".igpt }
            case is SoftBreak: literal = " "
            case is LineBreak: literal = "\n"
            case let html as InlineHTML: literal = html.rawHTML
            default:
                if item.childCount == 0 { literal = item.format() }
            }
            if let literal {
                if attributes[.font] == nil {
                    attributes[.font] = font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(traits))
                        .map { UIFont(descriptor: $0, size: font.pointSize) } ?? font
                }
                let text = NSMutableAttributedString(string: literal, attributes: attributes)
                if attributes[.link] == nil, item is Markdown.Text || item is InlineCode {
                    detectLinks(in: text)
                }
                output.append(text)
            } else {
                appendChildren(item, traits: traits, attributes: attributes)
            }
        }

        // Accept paired anchor tags only. No HTML execution or resource fetching.
        func appendChildren(_ parent: Markup, traits: UIFontDescriptor.SymbolicTraits,
                            attributes: [NSAttributedString.Key: Any]) {
            var anchor: (url: URL, start: Int)?
            for child in parent.children {
                if let tag = (child as? InlineHTML)?.rawHTML, attributes[.link] == nil {
                    if let url = ChatLinks.anchorURL(tag) {
                        anchor = (url, output.length)
                        continue
                    }
                    if tag.lowercased() == "</a>", let active = anchor {
                        if output.length == active.start {
                            output.append(NSAttributedString(string: active.url.absoluteString, attributes: [.font: font]))
                        }
                        let range = NSRange(location: active.start, length: output.length - active.start)
                        output.addAttribute(.link, value: active.url, range: range)
                        anchor = nil
                        continue
                    }
                }
                append(child, traits: traits, attributes: attributes)
            }
            if let anchor {
                output.append(NSAttributedString(string: " " + anchor.url.absoluteString,
                                                 attributes: [.font: font, .link: anchor.url]))
            }
        }

        appendChildren(node, traits: traits, attributes: [.foregroundColor: UIColor.label])
        return output
    }
}

@MainActor
private final class ChatLinkTextView: UITextView, UIGestureRecognizerDelegate {
    func installLinkTap() {
        let recognizer = UITapGestureRecognizer(target: self, action: #selector(openLink(_:)))
        recognizer.delegate = self
        for case let other as UITapGestureRecognizer in gestureRecognizers ?? [] {
            other.require(toFail: recognizer)
        }
        addGestureRecognizer(recognizer)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        link(at: touch.location(in: self)) != nil
    }

    @objc private func openLink(_ recognizer: UITapGestureRecognizer) {
        guard let url = link(at: recognizer.location(in: self)) else { return }
        UIApplication.shared.open(url)
    }

    private func link(at point: CGPoint) -> URL? {
        guard let text = attributedText, text.length > 0 else { return nil }
        let location = CGPoint(x: point.x - textContainerInset.left, y: point.y - textContainerInset.top)
        let manager = layoutManager
        manager.ensureLayout(for: textContainer)
        let glyph = manager.glyphIndex(for: location, in: textContainer)
        guard glyph < manager.numberOfGlyphs else { return nil }
        let index = manager.characterIndexForGlyph(at: glyph)
        var range = NSRange()
        guard index < text.length, let value = text.attribute(.link, at: index, effectiveRange: &range) else { return nil }
        // Test the link segment on this line, including whitespace within the label.
        var line = NSRange()
        _ = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: &line)
        let segment = NSIntersectionRange(line, manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil))
        guard segment.length > 0, manager.boundingRect(forGlyphRange: segment, in: textContainer)
            .insetBy(dx: -2, dy: -3).contains(location) else { return nil }
        return ChatLinks.url((value as? URL)?.absoluteString ?? (value as? String))
    }
}

@MainActor
private final class ChatLinkInteraction: NSObject, UITextViewDelegate {
    static let shared = ChatLinkInteraction()

    func textView(_ textView: UITextView, editMenuForTextIn range: NSRange,
                  suggestedActions: [UIMenuElement]) -> UIMenu? {
        var parent: UIResponder? = textView
        while let current = parent, !(current is ChatViewController) { parent = current.next }
        guard let page = parent as? ChatViewController, range.length > 0 else { return nil }
        let selection = (textView.text as NSString).substring(with: range)
        let quote = UIAction(title: "Цитировать".igpt, image: UIImage(systemName: "text.quote")) { [weak page] _ in
            page?.quote(selection)
        }
        return UIMenu(children: [quote] + suggestedActions)
    }

    func textView(_ textView: UITextView, shouldInteractWith url: URL,
                  in characterRange: NSRange, interaction: UITextItemInteraction) -> Bool {
        guard let destination = ChatLinks.url(url.absoluteString) else { return false }
        guard interaction == .invokeDefaultAction else { return true }
        UIApplication.shared.open(destination)
        return false
    }
}

final class ChatMessageCell: UITableViewCell {
    private let card = ChatMarkdown.stack()
    private let actions = UIStackView()
    private lazy var emptyActions = actions.heightAnchor.constraint(equalToConstant: 0)
    private lazy var responseEdges = [
        card.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 12),
        card.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -12),
        actions.leadingAnchor.constraint(equalTo: card.leadingAnchor)
    ]
    private lazy var userWidth = card.widthAnchor.constraint(equalToConstant: 0)
    private lazy var userEdges = [
        card.rightAnchor.constraint(equalTo: contentView.rightAnchor, constant: -12),
        card.leftAnchor.constraint(greaterThanOrEqualTo: contentView.leftAnchor, constant: 12),
        card.widthAnchor.constraint(lessThanOrEqualTo: contentView.widthAnchor, multiplier: ChatPreferences.width.fraction),
        actions.trailingAnchor.constraint(equalTo: card.trailingAnchor),
        userWidth
    ]
    private var message: ChatMessage?
    private var renderedBlocks: [Markup] = []
    private var interruptionLabel: UILabel?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        backgroundColor = .clear
        card.isLayoutMarginsRelativeArrangement = true
        card.layer.cornerRadius = ChatPreferences.shape.radius
        card.layer.cornerCurve = .continuous
        card.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(card)
        actions.translatesAutoresizingMaskIntoConstraints = false
        actions.alignment = .center
        actions.spacing = 2
        contentView.addSubview(actions)
        userWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 4),
            actions.topAnchor.constraint(equalTo: card.bottomAnchor),
            actions.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -4),
            actions.leadingAnchor.constraint(greaterThanOrEqualTo: contentView.leadingAnchor, constant: 8),
            actions.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor, constant: -8)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    func configureActions(menu: UIMenu?, marked: Bool, speak: (() -> Void)?, versions: ChatRecord.Versions?, enabled: Bool,
                          select: @escaping (Int) -> Void, perform: (() -> Void)?) {
        for view in actions.arrangedSubviews { view.removeFromSuperview() }
        emptyActions.isActive = versions == nil && perform == nil
        func button(_ symbol: String, _ label: String, available: Bool = true, action: @escaping () -> Void) {
            let item = UIButton(type: .system, primaryAction: UIAction { _ in action() })
            item.setImage(UIImage(systemName: symbol), for: .normal)
            item.accessibilityLabel = label
            item.isEnabled = available
            item.tintColor = .secondaryLabel
            item.widthAnchor.constraint(equalToConstant: 44).isActive = true
            item.heightAnchor.constraint(equalToConstant: 40).isActive = true
            actions.addArrangedSubview(item)
        }
        if let versions {
            let position = versions.selected
            button("chevron.left", "Предыдущий вариант".igpt, available: enabled && position > 0) { select(position - 1) }
            let number = UILabel()
            number.font = .preferredFont(forTextStyle: .footnote)
            number.textColor = .secondaryLabel
            number.text = "\(position + 1) / \(versions.paths.count)"
            actions.addArrangedSubview(number)
            button("chevron.right", "Следующий вариант".igpt, available: enabled && position + 1 < versions.paths.count) {
                select(position + 1)
            }
        }
        if let menu {
            let item = UIButton(type: .system)
            item.setImage(UIImage(systemName: marked ? "bookmark.fill" : "ellipsis.circle"), for: .normal)
            item.accessibilityLabel = "Действия с сообщением".igpt
            item.menu = menu
            item.showsMenuAsPrimaryAction = true
            item.widthAnchor.constraint(equalToConstant: 40).isActive = true
            actions.addArrangedSubview(item)
        }
        if let speak { button("speaker.wave.2", "Прочитать вслух".igpt, action: speak) }
        if let perform {
            let edit = message?.role == .user
            button(edit ? "pencil" : "arrow.clockwise", edit ? "Изменить сообщение".igpt : "Новый вариант ответа".igpt,
                   available: enabled, action: perform)
        }
    }

    func configure(_ message: ChatMessage) {
        if let current = self.message, current.role == message.role, current.text == message.text,
           current.interrupted == message.interrupted, current.attachments == message.attachments { return }
        if self.message?.role != message.role {
            clearBody()
            NSLayoutConstraint.deactivate(responseEdges + userEdges)
            NSLayoutConstraint.activate(message.role == .user ? userEdges : responseEdges)
        }
        self.message = message
        renderBody(message)
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if let message, traitCollection.preferredContentSizeCategory != previousTraitCollection?.preferredContentSizeCategory
            || traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
            clearBody()
            renderBody(message)
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        for item in actions.arrangedSubviews { item.removeFromSuperview() }
        clearBody()
        message = nil
        NSLayoutConstraint.deactivate(responseEdges + userEdges)
    }

    private func clearBody() {
        for view in card.arrangedSubviews { view.removeFromSuperview() }
        renderedBlocks.removeAll()
        interruptionLabel = nil
    }

    private func renderBody(_ message: ChatMessage) {
        switch message.role {
        case .assistant:
            card.backgroundColor = .clear
            card.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 5, leading: 0, bottom: 5, trailing: 0)
            interruptionLabel?.removeFromSuperview()
            interruptionLabel = nil
            ChatMarkdown.render(message.text, in: card, previous: &renderedBlocks)
            if message.interrupted {
                let status = bodyLabel("Ответ прерван".igpt)
                status.font = .preferredFont(forTextStyle: .footnote)
                status.textColor = .secondaryLabel
                card.addArrangedSubview(status)
                interruptionLabel = status
            }
        case .user:
            clearBody()
            card.backgroundColor = .secondarySystemGroupedBackground
            card.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 9, leading: 12, bottom: 9, trailing: 12)
            let font = ChatPreferences.bodyFont()
            let files = message.supportedAttachments
            let names = files.map {
                switch $0.kind {
                case .audio: return $0.name
                case .image: return "Фото: ".igpt + $0.name
                case .pdf, .text: return "Файл: ".igpt + $0.name
                }
            }
            let text = message.text.isEmpty && files.isEmpty ? "Вложение недоступно".igpt : message.text
            let lines = text.components(separatedBy: .newlines) + names
            let width = lines.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
            userWidth.constant = ceil(width) + 25
            if let xml = ChatSVG.document(text) {
                userWidth.constant = 350
                card.addArrangedSubview(ChatSVGPreview(xml: xml))
            } else if !text.isEmpty {
                card.addArrangedSubview(ChatMarkdown.plain(text, links: true))
            }
            for (file, name) in zip(files, names) {
                if file.kind == .image {
                    userWidth.constant = max(userWidth.constant, 300)
                    card.addArrangedSubview(ChatPhoto(file))
                    continue
                }
                if file.kind == .text, let contents = String(data: file.data, encoding: .utf8),
                   let xml = ChatSVG.document(contents) {
                    userWidth.constant = 350
                    card.addArrangedSubview(ChatSVGPreview(xml: xml))
                }
                card.addArrangedSubview(ChatMarkdown.plain(name, style: .footnote))
            }
        }
    }
}
