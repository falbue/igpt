import ImageIO
import UIKit

/// A local attachment, independent of Photos authorization and network access.
final class ChatPhoto: UIControl {
    private static let queue = DispatchQueue(label: "igpt.photo.thumbnail", qos: .userInitiated)
    private let file: ChatAttachment
    private let preview = UIImageView()
    private let fallback = UILabel()

    init(_ file: ChatAttachment, compact: Bool = false) {
        self.file = file
        super.init(frame: .zero)
        isAccessibilityElement = true
        accessibilityLabel = "Фото: ".igpt + file.name
        accessibilityHint = "Открыть на весь экран".igpt
        accessibilityTraits = [.image, .button]
        backgroundColor = .tertiarySystemFill
        layer.cornerRadius = compact ? 8 : 12
        layer.cornerCurve = .continuous
        clipsToBounds = true

        preview.contentMode = compact ? .scaleAspectFill : .scaleAspectFit
        preview.frame = bounds
        preview.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(preview)
        fallback.text = compact ? "…" : file.name
        fallback.font = .preferredFont(forTextStyle: .footnote)
        fallback.textColor = .secondaryLabel
        fallback.lineBreakMode = .byTruncatingMiddle
        fallback.textAlignment = .center
        fallback.frame = bounds
        fallback.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(fallback)

        if compact {
            widthAnchor.constraint(equalToConstant: 44).isActive = true
            heightAnchor.constraint(equalToConstant: 44).isActive = true
        } else {
            // Reserve space before decoding so rows do not jump during scrolling.
            let ratio = Self.aspect(file.data)
            let height = heightAnchor.constraint(equalTo: widthAnchor, multiplier: min(1.3, max(0.35, ratio)))
            height.priority = UILayoutPriority(999)
            height.isActive = true
        }
        addTarget(self, action: #selector(expand), for: .touchUpInside)
        let size = compact ? 132 : 840
        let data = file.data
        Self.queue.async { [weak self] in
            guard self != nil, let image = ChatImages.thumbnail(data, size: size) else { return }
            DispatchQueue.main.async { [weak self] in
                self?.preview.image = image
                self?.fallback.isHidden = true
            }
        }
    }

    private static func aspect(_ data: Data) -> CGFloat {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = info[kCGImagePropertyPixelWidth] as? NSNumber,
              let h = info[kCGImagePropertyPixelHeight] as? NSNumber,
              w.doubleValue > 0, h.doubleValue > 0 else { return 1 }
        let rotated = (info[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        return CGFloat(rotated >= 5 ? w.doubleValue / h.doubleValue : h.doubleValue / w.doubleValue)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    @objc private func expand() {
        var parent = next
        while let current = parent {
            if let presenter = current as? UIViewController {
                ChatImageViewer.open(file, from: presenter)
                return
            }
            parent = current.next
        }
    }
}
