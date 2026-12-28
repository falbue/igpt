import UIKit
import PDFKit
import Markdown
import ImageIO

final class ChatIndex: UITableViewController, UISearchResultsUpdating {
    var section = 0
    var snapshot = ChatRecord()
    var jump: ((Int, [[ChatMessage]]) -> Void)?
    private var pages: [[ChatMessage]] = []
    private let search = UISearchController(searchResultsController: nil)
    private struct Row {
        let index: Int
        let title: String
        let text: String
        var file: ChatAttachment?
        var url: URL?
    }
    private var rows: [Row] = []
    private var visible: [Row] = []

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.backgroundColor = groupedBackground
        tableView.keyboardDismissMode = .interactive
        title = ["Поиск в чате".igpt, "Закладки".igpt, "Галерея и файлы".igpt][section]
        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done, target: self, action: #selector(close))
        search.searchResultsUpdater = self
        search.obscuresBackgroundDuringPresentation = false
        search.searchBar.placeholder = "Поиск".igpt
        navigationItem.searchController = search
        navigationItem.hidesSearchBarWhenScrolling = false
        definesPresentationContext = true
        tableView.backgroundView = notice("Загрузка…".igpt)
        let record = snapshot
        let mode = section
        Task {
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    let pages = try (record.earlier ?? []).map { try $0.decode() }
                    let messages = pages.flatMap { $0 } + record.messages
                    var rows: [Row] = []
                    for (i, message) in messages.enumerated() {
                        if mode == 2 {
                            for file in message.supportedAttachments {
                                rows.append(Row(index: i, title: file.name, text: ByteCountFormatter.string(fromByteCount: Int64(file.data.count), countStyle: .file), file: file))
                            }
                            if message.text.contains("![") {
                                for url in ChatImages.links(Document(parsing: message.text)) {
                                    rows.append(Row(index: i, title: url.lastPathComponent, text: url.host ?? "", url: url))
                                }
                            }
                        } else if mode == 0 || message.bookmarked == true {
                            let names = message.supportedAttachments.map(\.name)
                            rows.append(Row(index: i, title: message.role == .user ? "Моё сообщение".igpt : "Ответ".igpt,
                                            text: ([message.text] + names).joined(separator: "\n")))
                        }
                    }
                    return (pages, rows)
                }.value
                pages = result.0
                rows = result.1
                updateSearchResults(for: search)
            } catch { tableView.backgroundView = notice("Не удалось открыть историю".igpt) }
        }
    }

    private func notice(_ text: String) -> UILabel {
        let label = bodyLabel(text)
        label.textAlignment = .center
        label.textColor = .secondaryLabel
        return label
    }

    @objc private func close() { navigationController?.dismiss(animated: true) }

    func updateSearchResults(for searchController: UISearchController) {
        let query = search.searchBar.text ?? ""
        visible = rows.filter { query.isEmpty || $0.text.localizedStandardContains(query) || $0.title.localizedStandardContains(query) }
        tableView.backgroundView = visible.isEmpty ? notice("Ничего не найдено".igpt) : nil
        tableView.reloadData()
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { visible.count }

    override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        let row = visible[path.row]
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        cell.textLabel?.text = row.title
        cell.detailTextLabel?.numberOfLines = 3
        cell.detailTextLabel?.text = row.text
        if let query = search.searchBar.text, !query.isEmpty, let match = row.text.localizedStandardRange(of: query) {
            let start = row.text.index(match.lowerBound, offsetBy: -30, limitedBy: row.text.startIndex) ?? row.text.startIndex
            cell.detailTextLabel?.text = String(row.text[start...].prefix(200))
        }
        if let file = row.file, file.kind == .image {
            cell.imageView?.image = ChatImages.thumbnail(file.data, size: 120)
        } else {
            cell.imageView?.image = UIImage(systemName: row.url != nil ? "photo" : section == 1 ? "bookmark.fill" : section == 2 ? "doc" : "bubble.left")
        }
        cell.accessoryType = .disclosureIndicator
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
        let row = visible[path.row]
        if let file = row.file {
            let preview = UIViewController()
            preview.title = file.name
            preview.view.backgroundColor = appBackground
            let content: UIView
            switch file.kind {
            case .pdf:
                let pdf = PDFView()
                pdf.document = PDFDocument(data: file.data)
                pdf.autoScales = true
                content = pdf
            case .image:
                let photo = UIImageView(image: UIImage(data: file.data))
                photo.contentMode = .scaleAspectFit
                content = photo
            case .text:
                let text = UITextView()
                text.isEditable = false
                text.font = ChatPreferences.bodyFont()
                text.text = String(decoding: file.data, as: UTF8.self)
                content = text
            case .audio: return
            }
            preview.view.addSubview(content)
            content.frame = preview.view.bounds
            content.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            navigationController?.pushViewController(preview, animated: true)
        } else if let url = row.url {
            let preview = UIViewController()
            preview.title = url.host
            preview.view.backgroundColor = appBackground
            let image = RemotePicture(url)
            image.translatesAutoresizingMaskIntoConstraints = false
            preview.view.addSubview(image)
            NSLayoutConstraint.activate([
                image.leadingAnchor.constraint(equalTo: preview.view.layoutMarginsGuide.leadingAnchor),
                image.trailingAnchor.constraint(equalTo: preview.view.layoutMarginsGuide.trailingAnchor),
                image.centerYAnchor.constraint(equalTo: preview.view.centerYAnchor)
            ])
            navigationController?.pushViewController(preview, animated: true)
        } else {
            let action = jump
            let older = pages
            navigationController?.dismiss(animated: true) { action?(row.index, older) }
        }
    }
}

enum ChatImages {
    static func links(_ node: Markup) -> [URL] {
        if let image = node as? Markdown.Image, let source = image.source, let url = URL(string: source),
           url.scheme?.lowercased() == "https", url.user == nil, url.password == nil, url.host?.isEmpty == false {
            return [url]
        }
        return node.children.flatMap { links($0) }
    }

    static func thumbnail(_ data: Data, size: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                       kCGImageSourceCreateThumbnailWithTransform: true,
                                       kCGImageSourceThumbnailMaxPixelSize: size]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    static func load(_ url: URL) async throws -> UIImage {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 25
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: URLRequest(url: url), delegate: NoRedirect())
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              ["image/png", "image/jpeg", "image/gif", "image/webp", "image/heic"].contains(response.mimeType ?? ""),
              response.expectedContentLength <= ChatAttachment.maxFileBytes else { throw URLError(.badServerResponse) }
        var data = Data()
        for try await byte in bytes {
            guard data.count < ChatAttachment.maxFileBytes else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        guard let image = thumbnail(data, size: 1440) else { throw URLError(.cannotDecodeContentData) }
        return image
    }
}

final class RemotePicture: UIStackView {
    private var fetch: Task<Void, Never>?
    init(_ url: URL) {
        super.init(frame: .zero)
        axis = .vertical
        let button = UIButton(configuration: .tinted())
        button.configuration?.image = UIImage(systemName: "photo")
        button.configuration?.imagePadding = 6
        button.configuration?.title = "Показать · ".igpt + (url.host ?? "")
        button.configuration?.titleLineBreakMode = .byTruncatingMiddle
        let buttonHeight = button.heightAnchor.constraint(equalToConstant: 44)
        buttonHeight.priority = .defaultHigh
        buttonHeight.isActive = true
        addArrangedSubview(button)
        let picture = UIImageView()
        picture.contentMode = .scaleAspectFit
        let imageHeight = picture.heightAnchor.constraint(equalToConstant: 240)
        imageHeight.priority = UILayoutPriority(999)
        imageHeight.isActive = true
        picture.isHidden = true
        addArrangedSubview(picture)
        button.addAction(UIAction { [weak self, weak button, weak picture] _ in
            button?.isEnabled = false
            button?.configuration?.showsActivityIndicator = true
            self?.fetch = Task { [weak button, weak picture] in
                do {
                    let image = try await ChatImages.load(url)
                    try Task.checkCancellation()
                    picture?.image = image
                    picture?.isHidden = false
                    button?.isHidden = true
                    var parent = picture?.superview
                    while let current = parent {
                        if let table = current as? UITableView { table.performBatchUpdates(nil); break }
                        parent = current.superview
                    }
                } catch {
                    button?.configuration?.showsActivityIndicator = false
                    button?.configuration?.title = "Повторить · ".igpt + (url.host ?? "")
                    button?.isEnabled = true
                }
            }
        }, for: .touchUpInside)
    }
    @available(*, unavailable)
    required init(coder: NSCoder) { super.init(frame: .zero) }
    deinit { fetch?.cancel() }
}
