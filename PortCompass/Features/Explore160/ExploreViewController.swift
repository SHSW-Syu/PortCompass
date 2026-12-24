import UIKit

@MainActor
final class ExploreViewController: UIViewController {
    private let gbfsRepository: GBFSRepositoryProtocol

    init(gbfsRepository: GBFSRepositoryProtocol) {
        self.gbfsRepository = gbfsRepository
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = AppColors.surfaceSecondaryUI

        let label = UILabel()
        label.text = "160円で行けるここ（22分安心探索圏）"
        label.font = .systemFont(ofSize: 16, weight: .semibold)
        label.textColor = AppColors.textSecondaryUI
        label.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
    }
}
