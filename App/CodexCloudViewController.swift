import UIKit

final class CodexCloudViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Codex"
        view.backgroundColor = appBackground

        let status = bodyLabel("Облачные задачи Codex пока недоступны в igpt.")
        status.textAlignment = .center
        view.addSubview(status)

        let safeArea = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            status.leadingAnchor.constraint(equalTo: safeArea.leadingAnchor, constant: 24),
            status.trailingAnchor.constraint(equalTo: safeArea.trailingAnchor, constant: -24),
            status.centerYAnchor.constraint(equalTo: safeArea.centerYAnchor)
        ])
    }
}
