import UIKit
import UniformTypeIdentifiers

@MainActor
enum Diagnostics {
    static var last = "—"
    static func record(_ error: Error) {
        if let service = error as? ChatServiceFailure {
            last = "HTTP \(service.status)"
        } else if let auth = error as? AuthIssue {
            switch auth {
            case .network: last = "NETWORK"
            case .keychain(let status): last = "KEYCHAIN \(status)"
            case .callback: last = "CALLBACK"
            case .identity: last = "IDENTITY"
            case .invalidGrant: last = "SIGN_IN_REQUIRED"
            case .permission: last = "PERMISSION"
            case .server: last = "SERVER"
            case .cancelled: break
            }
        } else if error is ChatResponseIssue { last = "STREAM" }
        else { last = "LOCAL" }
    }

    static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0" }
    static var report: String {
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "igpt \(version) (\(build))\niOS \(UIDevice.current.systemVersion)\nThermal \(ProcessInfo.processInfo.thermalState.rawValue)\nError \(last)"
    }
}

final class DataController: UITableViewController, UIDocumentPickerDelegate {
    var history: ChatHistory?
    var sessions: ChatSessions?
    private var operation = 0
    private var temporary: URL?
    private var working = false
    private var update = ""
    private let actions = ["Сохранить резервную копию".igpt, "Перенести настройки".igpt, "Восстановить чаты".igpt, "Загрузить настройки".igpt]

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.backgroundColor = groupedBackground
        tableView.keyboardDismissMode = .interactive
        title = "Данные и диагностика".igpt
    }

    override func numberOfSections(in tableView: UITableView) -> Int { 2 }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        section == 0 ? (history == nil ? 0 : actions.count) : 2
    }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        section == 0 ? "Резервная копия".igpt : "Диагностика".igpt
    }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        if section == 1 { return Diagnostics.report + "\n" + update }
        return history == nil ? "Сначала войдите через ChatGPT.".igpt :
            "Копия содержит чаты текущего аккаунта, включая корзину, проекты, черновики и настройки. Настройки включают память, роли и промпты. Файл без пароля. Храните его в безопасном месте. Вход и блокировка не переносятся.".igpt
    }

    override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        cell.textLabel?.numberOfLines = 0
        cell.textLabel?.text = path.section == 0 ? actions[path.row] : path.row == 0 ? "Скопировать отчёт".igpt : "Проверить обновления".igpt
        let symbols = ["externaldrive", "square.and.arrow.up", "tray.and.arrow.down", "gearshape"]
        cell.imageView?.image = UIImage(systemName: path.section == 0 ? symbols[path.row] : path.row == 0 ? "doc.on.doc" : "arrow.clockwise")
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
        tableView.deselectRow(at: path, animated: true)
        guard !working else { return }
        if path.section == 1 {
            if path.row == 0 {
                UIPasteboard.general.setItems([[UTType.plainText.identifier: Diagnostics.report]],
                    options: [.localOnly: true, .expirationDate: Date(timeIntervalSinceNow: 300)])
                message("Отчёт скопирован".igpt)
            } else { checkUpdates() }
            return
        }
        guard let history, sessions?.busy == false else { message("Дождитесь завершения ответов.".igpt); return }
        operation = path.row
        if operation < 2 {
            let settings = operation == 1
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("igpt-\(UUID().uuidString).igpt")
            temporary = url
            progress(true)
            Task {
                do {
                    try await Task.detached { try ChatBackup.export(history, to: url, settingsOnly: settings) }.value
                    progress(false)
                    let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
                    picker.delegate = self
                    present(picker, animated: true)
                } catch { failure(error) }
            }
        } else {
            let detail = operation == 2 ? "Чаты и проекты добавятся как копии. Настройки останутся прежними.".igpt :
                "Настройки, память, роли и промпты заменятся данными из файла. Чаты останутся прежними.".igpt
            let dialog = UIAlertController(title: "Выберите свою копию".igpt, message: detail, preferredStyle: .alert)
            dialog.addAction(UIAlertAction(title: "Отмена".igpt, style: .cancel))
            dialog.addAction(UIAlertAction(title: "Выбрать файл".igpt, style: .default) { [weak self] _ in
                let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.data])
                picker.delegate = self
                self?.present(picker, animated: true)
            })
            present(dialog, animated: true)
        }
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { cleanup() }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard operation >= 2, let history, let url = urls.first else { cleanup(); return }
        let settings = operation == 3
        progress(true)
        Task {
            do {
                let count = try await Task.detached {
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    return try ChatBackup.restore(history, from: url, settingsOnly: settings)
                }.value
                progress(false)
                if settings, let window = view.window { ChatPreferences.apply(to: window) }
                message(settings ? "Настройки восстановлены".igpt : String(format: "Добавлено чатов · %@".igpt, String(describing: count)))
            } catch { failure(error) }
        }
    }

    private func progress(_ active: Bool) {
        working = active
        navigationItem.hidesBackButton = active
        navigationController?.interactivePopGestureRecognizer?.isEnabled = !active
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.startAnimating()
        navigationItem.rightBarButtonItem = active ? UIBarButtonItem(customView: spinner) : nil
    }

    private func cleanup() {
        if let temporary { try? FileManager.default.removeItem(at: temporary) }
        temporary = nil
    }

    private func failure(_ error: Error) {
        cleanup()
        progress(false)
        Diagnostics.record(error)
        message("Не удалось обработать копию. Проверьте файл и свободное место.".igpt)
    }

    private func message(_ text: String) {
        let dialog = UIAlertController(title: text, message: nil, preferredStyle: .alert)
        dialog.addAction(UIAlertAction(title: "Закрыть".igpt, style: .cancel))
        present(dialog, animated: true)
    }

    private func checkUpdates() {
        progress(true)
        Task {
            struct Release: Decodable { let tag_name: String }
            defer { progress(false); tableView.reloadData() }
            do {
                let url = URL(string: "https://api.github.com/repos/falbue/igpt/releases/latest")!
                var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
                request.httpShouldHandleCookies = false
                let (data, response) = try await URLSession.shared.data(for: request)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                let tag = try JSONDecoder().decode(Release.self, from: data).tag_name
                let version = String(tag.drop(while: { $0 == "v" }))
                guard version.range(of: #"^\d+\.\d+\.\d+$"#, options: .regularExpression) != nil else { throw URLError(.badServerResponse) }
                update = version.compare(Diagnostics.version, options: .numeric) == .orderedDescending
                    ? "Доступно обновление · ".igpt + version + " · GitHub Releases" : "Установлена актуальная версия.".igpt
            } catch { update = "Не удалось проверить обновления.".igpt }
        }
    }
}
