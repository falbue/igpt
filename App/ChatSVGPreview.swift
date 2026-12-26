import SwiftDraw
import UIKit

@MainActor
final class ChatSVGPreview: UIView {
    private static let queue = DispatchQueue(label: "igpt.svg", qos: .userInitiated)
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 8
        cache.totalCostLimit = 8 * 1024 * 1024
        return cache
    }()

    private let picture = UIImageView()
    private let source = UITextView()
    private let mode = UISegmentedControl(items: ["SVG", "Код"])
    private let xml: String

    init(xml: String) {
        self.xml = xml
        super.init(frame: .zero)
        backgroundColor = .secondarySystemGroupedBackground
        layer.cornerRadius = 12
        clipsToBounds = true

        let copy = UIButton(type: .system)
        copy.setImage(UIImage(systemName: "doc.on.doc"), for: .normal)
        copy.accessibilityLabel = "Скопировать SVG"
        copy.addAction(UIAction { _ in UIPasteboard.general.string = xml }, for: .touchUpInside)
        mode.selectedSegmentIndex = 0
        mode.addAction(UIAction { [weak self] _ in self?.updateMode() }, for: .valueChanged)
        let header = UIStackView(arrangedSubviews: [mode, copy])
        header.alignment = .center
        header.spacing = 8
        picture.contentMode = .scaleAspectFit
        picture.backgroundColor = .white
        picture.isAccessibilityElement = true
        picture.accessibilityLabel = "Изображение SVG"
        source.backgroundColor = .clear
        source.isEditable = false
        source.isHidden = true
        source.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        for view in [header, picture, source] as [UIView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor),
            header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            header.trailingAnchor.constraint(equalTo: trailingAnchor),
            copy.widthAnchor.constraint(equalToConstant: 44),
            copy.heightAnchor.constraint(equalToConstant: 44),
            picture.topAnchor.constraint(equalTo: header.bottomAnchor),
            picture.leadingAnchor.constraint(equalTo: leadingAnchor),
            picture.trailingAnchor.constraint(equalTo: trailingAnchor),
            picture.heightAnchor.constraint(equalToConstant: 240),
            picture.bottomAnchor.constraint(equalTo: bottomAnchor),
            source.topAnchor.constraint(equalTo: picture.topAnchor),
            source.leadingAnchor.constraint(equalTo: leadingAnchor),
            source.trailingAnchor.constraint(equalTo: trailingAnchor),
            source.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        if let cached = Self.cache.object(forKey: xml as NSString) {
            picture.image = cached
        } else {
            Self.queue.async { [weak self] in
                guard self != nil else { return }
                let image = Self.render(xml)
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    if let image {
                        Self.cache.setObject(image, forKey: xml as NSString,
                                             cost: Int(image.size.width * image.size.height) * 4)
                        self.picture.image = image
                    } else {
                        self.mode.setEnabled(false, forSegmentAt: 0)
                        self.mode.selectedSegmentIndex = 1
                        self.updateMode()
                    }
                }
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    private func updateMode() {
        let showCode = mode.selectedSegmentIndex == 1
        if showCode, source.text.isEmpty { source.text = xml }
        picture.isHidden = showCode
        source.isHidden = !showCode
    }

    nonisolated private static func render(_ xml: String) -> UIImage? {
        guard let data = ChatSVG.validated(xml), let svg = SVG(data: data),
              (0.01...32768).contains(svg.size.width), (0.01...32768).contains(svg.size.height)
        else { return nil }
        let scale = min(1024 / svg.size.width, 720 / svg.size.height)
        let size = CGSize(width: ceil(svg.size.width * scale), height: ceil(svg.size.height * scale))
        return svg.rasterize(size: size, scale: 1)
    }
}
