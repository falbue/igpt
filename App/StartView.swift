import UIKit

final class StartView: UIView {
    init(title: String, detail: String, button: String, action: @escaping () -> Void) {
        super.init(frame: .zero)
        let icon = UIImageView(image: UIImage(named: "AppIconSample"))
        icon.layer.cornerCurve = .continuous
        icon.layer.cornerRadius = 16
        icon.clipsToBounds = true
        let heading = bodyLabel(title)
        heading.font = .preferredFont(forTextStyle: .title2)
        heading.textAlignment = .center
        let note = bodyLabel(detail)
        note.font = .preferredFont(forTextStyle: .subheadline)
        note.textColor = .secondaryLabel
        note.textAlignment = .center
        let start = UIButton(configuration: .filled(), primaryAction: UIAction(title: button) { _ in action() })
        start.configuration?.cornerStyle = .capsule
        let stack = UIStackView(arrangedSubviews: [icon, heading, note, start])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 12
        stack.setCustomSpacing(20, after: note)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -42),
            icon.widthAnchor.constraint(equalToConstant: 68),
            icon.heightAnchor.constraint(equalToConstant: 68),
            start.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        ])
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil, !UIAccessibility.isReduceMotionEnabled else { return }
        alpha = 0
        UIView.animate(withDuration: 0.22) { self.alpha = 1 }
    }

    required init?(coder: NSCoder) { return nil }
}
