import SwiftDraw
import BeautifulMermaid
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

    static func clearCache() { cache.removeAllObjects() }

    private let picture = UIImageView()
    private let source = UITextView()
    private let mode = UISegmentedControl(items: ["SVG", "Код".igpt])
    private let xml: String

    private let mermaid: Bool

    init(xml: String, mermaid: Bool = false) {
        self.mermaid = mermaid
        self.xml = xml
        super.init(frame: .zero)
        backgroundColor = .secondarySystemGroupedBackground
        layer.cornerRadius = 12
        clipsToBounds = true

        let kind = mermaid ? "Mermaid" : "SVG"
        mode.setTitle(kind, forSegmentAt: 0)
        let copy = UIButton(type: .system)
        copy.setImage(UIImage(systemName: "doc.on.doc"), for: .normal)
        copy.accessibilityLabel = "Скопировать ".igpt + kind
        copy.addAction(UIAction { _ in UIPasteboard.general.string = xml }, for: .touchUpInside)
        mode.selectedSegmentIndex = 0
        mode.addAction(UIAction { [weak self] _ in self?.updateMode() }, for: .valueChanged)
        let header = UIStackView(arrangedSubviews: [mode, copy])
        header.alignment = .center
        header.spacing = 8
        picture.isUserInteractionEnabled = true
        picture.accessibilityTraits = [.button, .image]
        picture.accessibilityHint = "Открыть на весь экран".igpt
        picture.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(expand)))
        picture.contentMode = .scaleAspectFit
        picture.backgroundColor = .white
        picture.isAccessibilityElement = true
        picture.accessibilityLabel = "Изображение ".igpt + kind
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

        let cacheKey = kind + xml
        if ChatPreferences.cacheSVG, let cached = Self.cache.object(forKey: cacheKey as NSString) {
            picture.image = cached
        } else {
            Self.queue.asyncAfter(deadline: .now() + (mermaid ? 0.3 : 0)) { [weak self] in
                guard self != nil else { return }
                let image = mermaid ? Self.diagram(xml) : Self.render(xml)
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    if let image {
                        if ChatPreferences.cacheSVG && !ChatPreferences.hot {
                            Self.cache.setObject(image, forKey: cacheKey as NSString,
                                                 cost: Int(image.size.width * image.size.height) * 4)
                        }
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

    @objc private func expand() {
        guard let image = picture.image else { return }
        var parent = next
        while let current = parent {
            if let presenter = current as? UIViewController {
                let viewer = ChatImageViewer(image: image)
                viewer.title = mermaid ? "Mermaid" : "SVG"
                let navigation = UINavigationController(rootViewController: viewer)
                navigation.modalPresentationStyle = .fullScreen
                presenter.present(navigation, animated: !UIAccessibility.isReduceMotionEnabled)
                if mermaid { return }
                let document = xml
                Self.queue.async { [weak viewer] in
                    guard viewer != nil, let large = Self.render(document, width: 2048, height: 2048) else { return }
                    DispatchQueue.main.async { [weak viewer] in viewer?.display(large) }
                }
                return
            }
            parent = current.next
        }
    }

    private func updateMode() {
        let showCode = mode.selectedSegmentIndex == 1
        if showCode, source.text.isEmpty { source.text = xml }
        picture.isHidden = showCode
        source.isHidden = !showCode
    }

    nonisolated private static func diagram(_ source: String) -> UIImage? {
        guard source.utf8.count <= 12000, source.split(separator: "\n").count <= 120,
              let layout = try? MermaidRenderer.layout(source),
              (1...16000).contains(layout.width), (1...16000).contains(layout.height) else { return nil }
        let scale = min(2, 2048 / max(layout.width, layout.height))
        return MermaidImageRenderer().renderImage(from: layout, scale: CGFloat(scale))
    }

    nonisolated private static func render(_ xml: String, width: CGFloat = 1024, height: CGFloat = 720) -> UIImage? {
        guard let data = ChatSVG.validated(xml), let svg = SVG(data: data),
              (0.01...32768).contains(svg.size.width), (0.01...32768).contains(svg.size.height)
        else { return nil }
        let scale = min(width / svg.size.width, height / svg.size.height)
        let size = CGSize(width: ceil(svg.size.width * scale), height: ceil(svg.size.height * scale))
        return svg.rasterize(size: size, scale: 1)
    }
}

final class ChatImageViewer: UIViewController, UIScrollViewDelegate {
    static func open(_ file: ChatAttachment, from presenter: UIViewController) {
        guard let image = UIImage(data: file.data), presenter.presentedViewController == nil else { return }
        let viewer = ChatImageViewer(image: image)
        viewer.title = file.name
        let navigation = UINavigationController(rootViewController: viewer)
        navigation.modalPresentationStyle = .fullScreen
        presenter.present(navigation, animated: !UIAccessibility.isReduceMotionEnabled)
    }

    private let scroll = UIScrollView()
    private let picture: UIImageView
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    init(image: UIImage) {
        picture = UIImageView(image: image)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    deinit { try? FileManager.default.removeItem(at: folder) }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .close, target: self,
                                                           action: #selector(close))
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Сохранить PNG".igpt, style: .plain,
                                                            target: self, action: #selector(exportPNG))
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.backgroundColor = .white
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.delegate = self
        scroll.maximumZoomScale = 8
        picture.contentMode = .scaleAspectFit
        scroll.addSubview(picture)
        view.addSubview(scroll)
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: safe.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: safe.trailingAnchor)
        ])
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard picture.bounds.size != scroll.bounds.size else { return }
        scroll.zoomScale = 1
        picture.frame = CGRect(origin: .zero, size: scroll.bounds.size)
        scroll.contentSize = scroll.bounds.size
    }

    func display(_ image: UIImage) { picture.image = image }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }

    @objc private func close() { dismiss(animated: !UIAccessibility.isReduceMotionEnabled) }

    @objc private func exportPNG() {
        guard let image = picture.image else { return }
        navigationItem.rightBarButtonItem?.isEnabled = false
        let destination = folder.appendingPathComponent("igpt.png")
        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                Result {
                    guard let data = image.pngData() else { throw CocoaError(.fileWriteUnknown) }
                    try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(),
                                                            withIntermediateDirectories: true)
                    try data.write(to: destination, options: [.atomic, .completeFileProtection])
                }
            }.value
            guard let self else {
                try? FileManager.default.removeItem(at: destination.deletingLastPathComponent())
                return
            }
            navigationItem.rightBarButtonItem?.isEnabled = true
            switch result {
            case .success:
                present(UIDocumentPickerViewController(forExporting: [destination], asCopy: true), animated: true)
            case .failure:
                let alert = UIAlertController(title: "Не удалось сохранить PNG".igpt, message: nil, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "Закрыть".igpt, style: .cancel))
                present(alert, animated: true)
            }
        }
    }
}
