import LocalAuthentication
import UIKit

@MainActor
final class AppLock {
    static var enabled: Bool { UserDefaults.standard.bool(forKey: "privacy.requireAuthentication") }

    static func configure(enabled: Bool) async throws {
        let context = LAContext()
        let policy: LAPolicy = enabled ? .deviceOwnerAuthenticationWithBiometrics : .deviceOwnerAuthentication
        let reason = enabled ? "Включить блокировку igpt".igpt : "Выключить блокировку igpt".igpt
        if try await context.evaluatePolicy(policy, localizedReason: reason) {
            UserDefaults.standard.set(enabled, forKey: "privacy.requireAuthentication")
        }
    }

    var onReveal: (() -> Void)?
    private weak var content: UIWindow?
    private var cover: UIWindow?
    private var authentication: LAContext?
    private var needsUnlock = false
    private var promptOnActivation = false

    func launch(_ window: UIWindow) {
        content = window
        if Self.enabled { lock() } else { window.makeKeyAndVisible() }
    }

    func shield() {
        guard Self.enabled, cover == nil else { return }
        let shield = UIWindow(frame: UIScreen.main.bounds)
        shield.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.alert.rawValue + 1)
        let screen = UIViewController()
        screen.view.backgroundColor = appBackground
        let button = UIButton(configuration: .filled(), primaryAction: UIAction { [weak self] _ in
            self?.unlock()
        })
        button.configuration?.image = UIImage(systemName: "lock.fill")
        button.configuration?.imagePadding = 8
        button.configuration?.title = "Разблокировать igpt".igpt
        button.translatesAutoresizingMaskIntoConstraints = false
        screen.view.addSubview(button)
        NSLayoutConstraint.activate([
            button.centerXAnchor.constraint(equalTo: screen.view.centerXAnchor),
            button.centerYAnchor.constraint(equalTo: screen.view.centerYAnchor),
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 48)
        ])
        shield.rootViewController = screen
        shield.overrideUserInterfaceStyle = ChatPreferences.theme.style
        shield.tintColor = ChatPreferences.accent.color
        cover = shield
        shield.isHidden = false
    }

    func lock() {
        guard Self.enabled else { return }
        authentication?.invalidate()
        authentication = nil
        needsUnlock = true
        promptOnActivation = true
        shield()
        content?.endEditing(true)
        content?.isHidden = true
        cover?.makeKeyAndVisible()
    }

    func activate() {
        if !needsUnlock {
            if cover != nil { reveal() }
        } else if promptOnActivation {
            promptOnActivation = false
            unlock()
        }
    }

    private func unlock() {
        guard needsUnlock, authentication == nil, UIApplication.shared.applicationState == .active else { return }
        let context = LAContext()
        authentication = context
        Task {
            let success = try? await context.evaluatePolicy(.deviceOwnerAuthentication,
                                                            localizedReason: "Открыть чаты igpt".igpt)
            guard authentication === context else { return }
            authentication = nil
            guard success == true, UIApplication.shared.applicationState != .background else { return }
            needsUnlock = false
            if UIApplication.shared.applicationState == .active { reveal() }
        }
    }

    private func reveal() {
        content?.makeKeyAndVisible()
        cover?.isHidden = true
        cover = nil
        onReveal?()
    }
}
