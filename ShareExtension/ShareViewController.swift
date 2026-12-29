import UIKit

/// "Cast to TV" in the share sheet. For now it only says what it is and closes; what was shared is
/// not read.
final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground

        let title = UILabel()
        title.text = "Cast to TV"
        title.font = .preferredFont(forTextStyle: .title1)
        title.adjustsFontForContentSizeCategory = true
        title.accessibilityTraits.insert(.header)
        let close = UIButton(
            configuration: .bordered(),
            primaryAction: UIAction(title: "Close") { [weak self] _ in
                self?.extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
            })

        let stack = UIStackView(arrangedSubviews: [title, close])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor),
            close.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])
    }
}
