import UIKit

@MainActor
final class MainTabBarController: UITabBarController {
    private let gbfsRepository: GBFSRepositoryProtocol

    init(gbfsRepository: GBFSRepositoryProtocol = GBFSRepository()) {
        self.gbfsRepository = gbfsRepository
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        configureNativeAppearance()
        setupTabs()
    }

    /// OS標準の半透明マテリアルを維持し、背面のボトムシートが自然に透過するように構成する
    private func configureNativeAppearance() {
        if ProcessInfo.processInfo.operatingSystemVersion.majorVersion < 26 {
            let appearance = UITabBarAppearance()
            appearance.configureWithDefaultBackground()
            tabBar.standardAppearance = appearance
            tabBar.scrollEdgeAppearance = appearance
        }
        tabBar.tintColor = AppColors.routeCyclingUI
        tabBar.unselectedItemTintColor = AppColors.textMutedUI
    }

    private func setupTabs() {
        let smartRouteVM = SmartRouteViewModel(gbfsRepository: gbfsRepository)
        let smartRouteVC = SmartRouteViewController(viewModel: smartRouteVM)
        smartRouteVC.tabBarItem = UITabBarItem(
            title: "スマート経路",
            image: UIImage(systemName: "point.topleft.down.curvedto.point.bottomright.up"),
            selectedImage: UIImage(systemName: "point.topleft.down.curvedto.point.bottomright.up.fill")
        )

        let exploreVC = ExploreViewController(gbfsRepository: gbfsRepository)
        exploreVC.tabBarItem = UITabBarItem(
            title: "160円探索圏",
            image: UIImage(systemName: "bicycle.circle"),
            selectedImage: UIImage(systemName: "bicycle.circle.fill")
        )

        viewControllers = [smartRouteVC, exploreVC]
    }
}
