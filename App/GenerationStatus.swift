import ActivityKit
import UIKit
import UserNotifications

@MainActor
final class GenerationStatus {
    private static var running: [UUID: GenerationStatus] = [:]
    private let id = UUID()
    private var background = UIBackgroundTaskIdentifier.invalid
    private var endActivity: (() -> Void)?

    static func reset() {
        if #available(iOS 16.1, *) {
            for activity in Activity<GenerationActivity>.activities {
                Task { await activity.end(using: nil, dismissalPolicy: .immediate) }
            }
        }
    }

    static func hideActivities() {
        for status in running.values { status.hide() }
    }

    private func hide() {
        endActivity?()
        endActivity = nil
    }

    func begin() {
        Self.running[id] = self
        background = UIApplication.shared.beginBackgroundTask(withName: "igpt.reply") { [weak self] in
            self?.hide()
            self?.releaseTime()
        }
        if #available(iOS 16.1, *), UserDefaults.standard.bool(forKey: "chat.live"),
           ActivityAuthorizationInfo().areActivitiesEnabled {
            do {
                let activity = try Activity<GenerationActivity>.request(
                    attributes: GenerationActivity(id: id), contentState: .init(started: Date()), pushType: nil)
                endActivity = { Task { await activity.end(using: nil, dismissalPolicy: .immediate) } }
            } catch {
                // ActivityKit can decline a request when the app is inactive or the system limit is reached.
            }
        }
    }

    private func releaseTime() {
        if background != .invalid {
            UIApplication.shared.endBackgroundTask(background)
            background = .invalid
        }
    }

    func finish(success: Bool, visible: Bool) {
        Self.running[id] = nil
        hide()
        defer { releaseTime() }
        guard success, UserDefaults.standard.bool(forKey: "chat.notify") else { return }
        if UIApplication.shared.applicationState == .active {
            if !visible { UIAccessibility.post(notification: .announcement, argument: "Ответ готов".igpt) }
            if !visible, let window = (UIApplication.shared.delegate as? AppDelegate)?.window {
                let label = UILabel()
                label.text = "  ✓  Ответ готов  ".igpt
                label.font = .preferredFont(forTextStyle: .headline)
                label.backgroundColor = .secondarySystemBackground
                label.layer.cornerRadius = 14
                label.clipsToBounds = true
                label.translatesAutoresizingMaskIntoConstraints = false
                window.addSubview(label)
                NSLayoutConstraint.activate([
                    label.centerXAnchor.constraint(equalTo: window.centerXAnchor),
                    label.topAnchor.constraint(equalTo: window.safeAreaLayoutGuide.topAnchor, constant: 6),
                    label.heightAnchor.constraint(greaterThanOrEqualToConstant: 40)
                ])
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { label.removeFromSuperview() }
            }
            return
        }
        let content = UNMutableNotificationContent()
        content.title = "igpt"
        content.body = "Ответ готов".igpt
        content.sound = .default
        let request = UNNotificationRequest(identifier: id.uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }
}
