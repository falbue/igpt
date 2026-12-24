import ImageIO
import UIKit

final class AccountAvatarView: UIView {
    private static let photoSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 15
        return URLSession(configuration: config)
    }()

    private let photo = UIImageView()
    private let initials = UILabel()
    private let ring = CAShapeLayer()

    init(diameter: CGFloat) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isUserInteractionEnabled = false

        let inset = diameter * 0.13
        photo.translatesAutoresizingMaskIntoConstraints = false
        photo.backgroundColor = .tertiarySystemFill
        photo.tintColor = .secondaryLabel
        photo.clipsToBounds = true
        photo.contentMode = .scaleAspectFill
        photo.layer.cornerRadius = (diameter - 2 * inset) / 2
        addSubview(photo)

        initials.translatesAutoresizingMaskIntoConstraints = false
        initials.font = .systemFont(ofSize: diameter * 0.33, weight: .semibold)
        initials.textAlignment = .center
        initials.textColor = .label
        addSubview(initials)

        ring.fillColor = nil
        ring.lineWidth = 1.5
        ring.lineDashPattern = [3, 3]
        layer.addSublayer(ring)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: diameter),
            heightAnchor.constraint(equalTo: widthAnchor),
            photo.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            photo.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
            photo.topAnchor.constraint(equalTo: topAnchor, constant: inset),
            photo.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -inset),
            initials.centerXAnchor.constraint(equalTo: centerXAnchor),
            initials.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        update(identity: nil, image: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        ring.frame = bounds
        ring.path = UIBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1)).cgPath
        ring.strokeColor = UIColor.tertiaryLabel.resolvedColor(with: traitCollection).cgColor
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        setNeedsLayout()
    }

    func update(identity: OpenAIIdentity?, image: UIImage?) {
        let name = identity?.name?.split(whereSeparator: \.isWhitespace).prefix(2)
        let letters = name?.compactMap(\.first).map { String($0) }.joined() ?? ""
        let firstEmailCharacter = (identity?.email?.first).map { String($0) } ?? ""
        initials.text = (letters.isEmpty ? firstEmailCharacter : letters).uppercased()
        initials.isHidden = image != nil || initials.text?.isEmpty != false
        if let image {
            photo.image = image
        } else if initials.isHidden {
            photo.image = UIImage(systemName: "person.crop.circle.fill")
        } else {
            photo.image = nil
        }
        ring.isHidden = identity == nil
    }

    static func image(from address: String) async -> UIImage? {
        guard let url = URL(string: address), url.scheme?.lowercased() == "https",
              url.host != nil, url.user == nil, url.password == nil else { return nil }

        let limit = 512 * 1024
        do {
            let (bytes, response) = try await photoSession.bytes(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  response.url?.scheme?.lowercased() == "https",
                  response.mimeType?.hasPrefix("image/") == true,
                  response.expectedContentLength <= Int64(limit) else { return nil }
            var data = Data()
            for try await byte in bytes {
                guard data.count < limit else { return nil }
                data.append(byte)
            }

            let options = [
                kCGImageSourceCreateThumbnailFromImageAlways as String: true,
                kCGImageSourceCreateThumbnailWithTransform as String: true,
                kCGImageSourceThumbnailMaxPixelSize as String: 192
            ] as CFDictionary
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
            return UIImage(cgImage: image)
        } catch {
            return nil
        }
    }
}
