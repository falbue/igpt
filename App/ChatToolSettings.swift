import AVFoundation
import UserNotifications
import UIKit

final class ChatToolSettings: UITableViewController {
    static let names = ["Промпты".igpt, "Фото".igpt, "Текст с фото".igpt]
    static let symbols = ["text.bubble", "photo", "text.viewfinder"]
    static func visible(_ index: Int) -> Bool { UserDefaults.standard.bool(forKey: "chat.tool.\(index)") }
    private let defaults = UserDefaults.standard

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.backgroundColor = groupedBackground
        tableView.keyboardDismissMode = .interactive
        title = "Инструменты чата".igpt
    }

    override func numberOfSections(in tableView: UITableView) -> Int { 3 }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        ["Кнопки у поля ввода".igpt, "Чтение вслух".igpt, "Генерация".igpt][section]
    }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        switch section {
        case 0: return "Промпты также доступны через / в пустом поле.".igpt
        case 2: return "Для обычных чатов. На экране блокировки виден только статус. При сворачивании приложения iOS ограничивает время фоновой работы.".igpt
        default: return nil
        }
    }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        if section == 0 { return 3 }
        if section == 2, #unavailable(iOS 16.1) { return 1 }
        return 2
    }

    override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        cell.selectionStyle = .none
        if path.section == 1 {
            if path.row == 0 {
                let button = UIButton(configuration: .tinted())
                let current = defaults.string(forKey: "chat.voice")
                let voices = AVSpeechSynthesisVoice.speechVoices().sorted { $0.language < $1.language }
                button.configuration?.title = voices.first { $0.identifier == current }?.name ?? "Авто".igpt
                button.showsMenuAsPrimaryAction = true
                let options: [AVSpeechSynthesisVoice?] = [nil] + voices.map { Optional($0) }
                button.menu = UIMenu(children: options.map { voice in
                    UIAction(title: voice.map { $0.name + " · " + $0.language } ?? "Авто".igpt,
                             state: voice?.identifier == current ? .on : .off) { [weak self] _ in
                        self?.defaults.set(voice?.identifier, forKey: "chat.voice")
                        self?.tableView.reloadData()
                    }
                })
                button.sizeToFit()
                cell.textLabel?.text = "Голос".igpt
                cell.accessoryView = button
            } else {
                let slider = UISlider(frame: CGRect(x: 0, y: 0, width: 145, height: 44))
                slider.minimumValue = 0.3
                slider.maximumValue = 0.65
                slider.value = defaults.object(forKey: "chat.rate") as? Float ?? AVSpeechUtteranceDefaultSpeechRate
                slider.addAction(UIAction { [weak slider] _ in
                    UserDefaults.standard.set(slider?.value, forKey: "chat.rate")
                }, for: .valueChanged)
                cell.textLabel?.text = "Скорость".igpt
                cell.accessoryView = slider
            }
            return cell
        }
        let input = path.section == 0
        let key = input ? "chat.tool.\(path.row)" : path.row == 0 ? "chat.notify" : "chat.live"
        cell.textLabel?.text = input ? Self.names[path.row] : path.row == 0 ? "Ответ готов".igpt : "Live Activities"
        if input { cell.imageView?.image = UIImage(systemName: Self.symbols[path.row]) }
        let toggle = UISwitch()
        toggle.isOn = defaults.bool(forKey: key)
        cell.accessoryView = toggle
        toggle.addAction(UIAction { [weak self, weak toggle] _ in
            guard let self, let toggle else { return }
            if key == "chat.notify" && toggle.isOn {
                toggle.isEnabled = false
                Task {
                    let allowed = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                    toggle.isEnabled = true
                    toggle.isOn = allowed == true
                    self.defaults.set(toggle.isOn, forKey: key)
                    if !toggle.isOn {
                        let dialog = UIAlertController(title: "Разрешите уведомления для igpt в настройках iOS".igpt, message: nil, preferredStyle: .alert)
                        dialog.addAction(UIAlertAction(title: "Закрыть".igpt, style: .cancel))
                        self.present(dialog, animated: true)
                    }
                }
            } else {
                self.defaults.set(toggle.isOn, forKey: key)
                if key == "chat.live" && !toggle.isOn { GenerationStatus.hideActivities() }
            }
        }, for: .valueChanged)
        return cell
    }
}
