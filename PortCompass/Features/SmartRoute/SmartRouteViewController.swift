import GoogleMaps
import Observation
import SwiftUI
import UIKit

/// SwiftUIオーバーレイの余白領域のタッチを背面のGMSMapViewへ透過させるホストビュー
private final class PassthroughHostingController<Content: View>: UIHostingController<Content> {
    override func loadView() {
        super.loadView()
        view.backgroundColor = .clear
    }
}

@MainActor
final class SmartRouteViewController: UIViewController, GMSMapViewDelegate {
    private let viewModel: SmartRouteViewModel
    private var mapView: GMSMapView!
    private var headerHost: UIHostingController<RouteSearchHeaderView>!
    private var sheetHost: UIHostingController<RouteCandidateSheetView>!

    private var ambientMarkers: [GMSMarker] = []
    private var routeOverlays: [GMSOverlay] = []

    init(viewModel: SmartRouteViewModel) {
        self.viewModel = viewModel
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupMapView()
        setupSwiftUIOverlays()
        observeViewModel()

        Task {
            await viewModel.loadInitialStations()
        }
    }

    private func setupMapView() {
        let camera = GMSCameraPosition.camera(
            withLatitude: viewModel.defaultCenter.latitude,
            longitude: viewModel.defaultCenter.longitude,
            zoom: 14.5
        )
        let options = GMSMapViewOptions()
        options.camera = camera
        options.frame = view.bounds

        let map = GMSMapView(options: options)
        map.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        map.delegate = self
        map.settings.compassButton = true

        if let styleURL = Bundle.main.url(forResource: "MapStyle", withExtension: "json") {
            map.mapStyle = try? GMSMapStyle(contentsOfFileURL: styleURL)
        }

        view.addSubview(map)
        self.mapView = map
    }

    private func setupSwiftUIOverlays() {
        let headerVC = PassthroughHostingController(rootView: RouteSearchHeaderView(viewModel: viewModel))
        headerVC.sizingOptions = .intrinsicContentSize
        addChild(headerVC)
        headerVC.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(headerVC.view)
        headerVC.didMove(toParent: self)
        self.headerHost = headerVC

        let sheetVC = PassthroughHostingController(rootView: RouteCandidateSheetView(viewModel: viewModel))
        sheetVC.sizingOptions = .intrinsicContentSize
        addChild(sheetVC)
        sheetVC.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(sheetVC.view)
        sheetVC.didMove(toParent: self)
        self.sheetHost = sheetVC

        NSLayoutConstraint.activate([
            headerVC.view.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            headerVC.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            headerVC.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            sheetVC.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            sheetVC.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            sheetVC.view.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
        ])
    }

    private func observeViewModel() {
        withObservationTracking {
            _ = viewModel.mapRevision
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.syncMapOverlays()
                self.observeViewModel()
            }
        }
    }

    // MARK: - Map Rendering

    private func syncMapOverlays() {
        // ルート選択中は推奨ルートと借返ポートに視線を集中させるため周辺ポートを抑える
        ambientMarkers.forEach { $0.map = nil }
        ambientMarkers.removeAll()

        routeOverlays.forEach { $0.map = nil }
        routeOverlays.removeAll()

        if let selected = viewModel.selectedRecommendation,
           let geometry = viewModel.selectedGeometry,
           let origin = viewModel.originPoint,
           let destination = viewModel.destinationPoint {
            renderSelectedRoute(
                recommendation: selected,
                geometry: geometry,
                origin: origin,
                destination: destination
            )
        } else {
            mapView.padding = UIEdgeInsets(top: 150, left: 12, bottom: 24, right: 12)
            renderAmbientStations(viewModel.nearbyStations)
        }
    }

    private func renderAmbientStations(_ stations: [Station]) {
        for station in stations {
            let marker = GMSMarker(position: station.coordinate)
            marker.title = station.name
            marker.snippet = "貸出可: \(station.bikesAvailable)台 / 返却枠: \(station.docksAvailable)"
            marker.icon = makePortBadgeImage(
                text: "\(station.bikesAvailable)",
                health: station.rentStockHealth,
                isHighlighted: false
            )
            marker.groundAnchor = CGPoint(x: 0.5, y: 0.5)
            marker.map = mapView
            ambientMarkers.append(marker)
        }
    }

    private func renderSelectedRoute(
        recommendation: RouteRecommendation,
        geometry: ThreeLegRouteGeometry,
        origin: PlacePoint,
        destination: PlacePoint
    ) {
        // 上下SwiftUIカードに隠れないようカメラ余白を設定
        mapView.padding = UIEdgeInsets(top: 160, left: 24, bottom: 220, right: 24)

        drawWalkDashedPolyline(coordinates: geometry.walkToPickup.coordinates)
        drawCyclingSolidPolyline(coordinates: geometry.ride.coordinates)
        drawWalkDashedPolyline(coordinates: geometry.walkFromDropoff.coordinates)

        let originMarker = GMSMarker(position: origin.coordinate)
        originMarker.title = "出発: \(origin.name)"
        originMarker.icon = makeEndpointImage(label: "発", fillColor: AppColors.routeWalkingUI)
        originMarker.groundAnchor = CGPoint(x: 0.5, y: 0.5)
        originMarker.map = mapView
        routeOverlays.append(originMarker)

        let pickupMarker = GMSMarker(position: recommendation.pickupStation.coordinate)
        pickupMarker.title = "借出: \(recommendation.pickupStation.name)"
        pickupMarker.snippet = "貸出可能 \(recommendation.pickupStation.bikesAvailable)台"
        pickupMarker.icon = makePortBadgeImage(
            text: "借\(recommendation.pickupStation.bikesAvailable)",
            health: recommendation.pickupStation.rentStockHealth,
            isHighlighted: true
        )
        pickupMarker.zIndex = 10
        pickupMarker.map = mapView
        routeOverlays.append(pickupMarker)

        let dropoffMarker = GMSMarker(position: recommendation.dropoffStation.coordinate)
        dropoffMarker.title = "返却: \(recommendation.dropoffStation.name)"
        dropoffMarker.snippet = "返却可能 \(recommendation.dropoffStation.docksAvailable)枠"
        dropoffMarker.icon = makePortBadgeImage(
            text: "返\(recommendation.dropoffStation.docksAvailable)",
            health: recommendation.dropoffStation.returnStockHealth,
            isHighlighted: true
        )
        dropoffMarker.zIndex = 10
        dropoffMarker.map = mapView
        routeOverlays.append(dropoffMarker)

        let destMarker = GMSMarker(position: destination.coordinate)
        destMarker.title = "目的: \(destination.name)"
        destMarker.icon = makeEndpointImage(label: "着", fillColor: AppColors.routeCyclingUI)
        destMarker.groundAnchor = CGPoint(x: 0.5, y: 0.5)
        destMarker.map = mapView
        routeOverlays.append(destMarker)

        var bounds = GMSCoordinateBounds(coordinate: origin.coordinate, coordinate: destination.coordinate)
        bounds = bounds.includingCoordinate(recommendation.pickupStation.coordinate)
        bounds = bounds.includingCoordinate(recommendation.dropoffStation.coordinate)
        mapView.animate(with: GMSCameraUpdate.fit(bounds, withPadding: 28))
    }

    private func drawWalkDashedPolyline(coordinates: [CLLocationCoordinate2D]) {
        guard coordinates.count >= 2 else { return }
        let path = GMSMutablePath()
        coordinates.forEach { path.add($0) }

        let polyline = GMSPolyline(path: path)
        polyline.strokeWidth = 4.5
        let styles: [GMSStrokeStyle] = [
            .solidColor(AppColors.routeWalkingUI),
            .solidColor(.clear)
        ]
        // 10m実線・8m空白の破線パターンで徒歩区間を表現
        polyline.spans = GMSStyleSpans(path, styles, [10, 8], .rhumb)
        polyline.zIndex = 2
        polyline.map = mapView
        routeOverlays.append(polyline)
    }

    private func drawCyclingSolidPolyline(coordinates: [CLLocationCoordinate2D]) {
        guard coordinates.count >= 2 else { return }
        let path = GMSMutablePath()
        coordinates.forEach { path.add($0) }

        let polyline = GMSPolyline(path: path)
        polyline.strokeWidth = 6.0
        polyline.strokeColor = AppColors.routeCyclingUI
        polyline.zIndex = 5
        polyline.map = mapView
        routeOverlays.append(polyline)
    }

    // MARK: - GMSMapViewDelegate

    func mapView(_ mapView: GMSMapView, didTapAt coordinate: CLLocationCoordinate2D) {
        view.endEditing(true)
        viewModel.activeField = nil
        viewModel.suggestions = []
    }

    func mapView(_ mapView: GMSMapView, idleAt position: GMSCameraPosition) {
        guard viewModel.selectedRecommendation == nil, position.zoom >= 13.5 else { return }
        Task {
            await viewModel.refreshViewportStations(center: position.target)
        }
    }

    // MARK: - Custom Marker Graphics

    private func makePortBadgeImage(text: String, health: StockHealth, isHighlighted: Bool) -> UIImage {
        let fill: UIColor
        switch health {
        case .sufficient: fill = AppColors.stockSafeUI
        case .criticalLow: fill = AppColors.stockWarningUI
        case .unavailable: fill = AppColors.stockUnavailableUI
        }

        let size = isHighlighted ? CGSize(width: 44, height: 28) : CGSize(width: 26, height: 26)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { _ in
            let rect = CGRect(origin: .zero, size: size).insetBy(dx: 1.5, dy: 1.5)
            let path = UIBezierPath(roundedRect: rect, cornerRadius: rect.height / 2)
            fill.setFill()
            path.fill()

            UIColor.white.setStroke()
            path.lineWidth = 2.0
            path.stroke()

            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: isHighlighted ? 11 : 10, weight: .bold),
                .foregroundColor: UIColor.white
            ]
            let str = NSAttributedString(string: text, attributes: attrs)
            let strSize = str.size()
            let point = CGPoint(
                x: (size.width - strSize.width) / 2,
                y: (size.height - strSize.height) / 2
            )
            str.draw(at: point)
        }
    }

    private func makeEndpointImage(label: String, fillColor: UIColor) -> UIImage {
        let size = CGSize(width: 28, height: 28)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { _ in
            let rect = CGRect(origin: .zero, size: size).insetBy(dx: 1.5, dy: 1.5)
            let path = UIBezierPath(ovalIn: rect)
            fillColor.setFill()
            path.fill()
            UIColor.white.setStroke()
            path.lineWidth = 2
            path.stroke()

            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 11, weight: .bold),
                .foregroundColor: UIColor.white
            ]
            let str = NSAttributedString(string: label, attributes: attrs)
            let s = str.size()
            str.draw(at: CGPoint(x: (size.width - s.width) / 2, y: (size.height - s.height) / 2))
        }
    }
}
