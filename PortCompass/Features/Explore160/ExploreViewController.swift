import GoogleMaps
import Observation
import SwiftUI
import UIKit

private final class ClearHostingController<Content: View>: UIHostingController<Content> {
    override func loadView() {
        super.loadView()
        view.backgroundColor = .clear
    }
}

@MainActor
final class ExploreViewController: UIViewController, GMSMapViewDelegate {
    private enum SheetDetent {
        case collapsed
        case medium
        case expanded

        var contentHeight: CGFloat {
            switch self {
            case .collapsed: return 84
            case .medium: return 268
            case .expanded: return 440
            }
        }

        var nextOnTap: SheetDetent {
            switch self {
            case .collapsed: return .medium
            case .medium: return .expanded
            case .expanded: return .medium
            }
        }
    }

    private enum MarkerPayload {
        case spot(String)
        case candidateBase(Station)
    }

    private let viewModel: ExploreViewModel
    private var mapView: GMSMapView!

    private let sheetContainer = UIView()
    private let grabberHeader = UIView()
    private let spotCountLabel = UILabel()
    private var sheetHeightConstraint: NSLayoutConstraint!
    private var currentDetent: SheetDetent = .medium
    private var dragStartHeight: CGFloat = 268

    private var activeOverlays: [GMSOverlay] = []

    init(viewModel: ExploreViewModel) {
        self.viewModel = viewModel
        super.init(nibName: nil, bundle: nil)
    }

    convenience init(gbfsRepository: GBFSRepositoryProtocol) {
        self.init(viewModel: ExploreViewModel(gbfsRepository: gbfsRepository))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupMapView()
        setupTopBanner()
        setupDraggableBottomSheet()
        observeMapState()
        observeCameraFocus()
        observeZoneFit()
        observeBaseSearchCameraJump()

        Task {
            await viewModel.loadInitialZoneIfNeeded()
        }
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        let targetHeight = totalHeight(for: currentDetent)
        sheetHeightConstraint.constant = targetHeight
        updateMapPadding(totalSheetHeight: targetHeight)
    }

    // MARK: - UI Setup

    private func setupMapView() {
        let camera = GMSCameraPosition.camera(
            withLatitude: viewModel.defaultAnchor.latitude,
            longitude: viewModel.defaultAnchor.longitude,
            zoom: 13.0
        )
        let options = GMSMapViewOptions()
        options.camera = camera
        options.frame = view.bounds

        let map = GMSMapView(options: options)
        map.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        map.delegate = self
        map.paddingAdjustmentBehavior = .never

        if let styleURL = Bundle.main.url(forResource: "MapStyle", withExtension: "json") {
            map.mapStyle = try? GMSMapStyle(contentsOfFileURL: styleURL)
        }

        view.addSubview(map)
        self.mapView = map
        updateMapPadding(totalSheetHeight: totalHeight(for: currentDetent))
    }

    private func setupTopBanner() {
        let bannerView = BaseStationBannerView(viewModel: viewModel) { [weak self] in
            guard let self else { return }
            if !self.viewModel.isSelectingBaseStation && self.currentDetent == .collapsed {
                self.snapSheet(to: .medium)
            }
            let center = self.mapView.camera.target
            let radius = self.currentVisibleRadiusMeters()
            Task {
                await self.viewModel.toggleBaseSelectionMode(
                    cameraCenter: center,
                    visibleRadiusMeters: radius
                )
            }
        }
        let host = ClearHostingController(rootView: bannerView)
        host.sizingOptions = .intrinsicContentSize
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        host.didMove(toParent: self)

        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
    }

    private func setupDraggableBottomSheet() {
        sheetContainer.backgroundColor = AppColors.surfacePrimaryUI
        sheetContainer.layer.cornerRadius = 18
        sheetContainer.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        sheetContainer.layer.shadowColor = UIColor.black.cgColor
        sheetContainer.layer.shadowOpacity = 0.10
        sheetContainer.layer.shadowRadius = 10
        sheetContainer.layer.shadowOffset = CGSize(width: 0, height: -3)
        sheetContainer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(sheetContainer)

        grabberHeader.translatesAutoresizingMaskIntoConstraints = false
        sheetContainer.addSubview(grabberHeader)

        let pill = UIView()
        pill.backgroundColor = AppColors.borderSubtleUI
        pill.layer.cornerRadius = 2.5
        pill.translatesAutoresizingMaskIntoConstraints = false
        grabberHeader.addSubview(pill)

        spotCountLabel.font = .systemFont(ofSize: 11, weight: .bold)
        spotCountLabel.textColor = AppColors.textMutedUI
        spotCountLabel.text = "返却ポート付きスポットを探索"
        spotCountLabel.translatesAutoresizingMaskIntoConstraints = false
        grabberHeader.addSubview(spotCountLabel)

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handleSheetPan(_:)))
        grabberHeader.addGestureRecognizer(pan)

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleGrabberTap))
        grabberHeader.addGestureRecognizer(tap)

        let sheetView = ExploreBottomSheetView(viewModel: viewModel) { [weak self] in
            self?.mapView.camera.target ?? CLLocationCoordinate2D(latitude: 35.7356, longitude: 139.7250)
        }
        let sheetContent = ClearHostingController(rootView: sheetView)
        addChild(sheetContent)
        sheetContent.view.translatesAutoresizingMaskIntoConstraints = false
        sheetContainer.addSubview(sheetContent.view)
        sheetContent.didMove(toParent: self)

        sheetHeightConstraint = sheetContainer.heightAnchor.constraint(
            equalToConstant: totalHeight(for: currentDetent)
        )

        NSLayoutConstraint.activate([
            sheetContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            sheetContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            sheetContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            sheetHeightConstraint,

            grabberHeader.topAnchor.constraint(equalTo: sheetContainer.topAnchor),
            grabberHeader.leadingAnchor.constraint(equalTo: sheetContainer.leadingAnchor),
            grabberHeader.trailingAnchor.constraint(equalTo: sheetContainer.trailingAnchor),
            grabberHeader.heightAnchor.constraint(equalToConstant: 36),

            pill.topAnchor.constraint(equalTo: grabberHeader.topAnchor, constant: 7),
            pill.centerXAnchor.constraint(equalTo: grabberHeader.centerXAnchor),
            pill.widthAnchor.constraint(equalToConstant: 38),
            pill.heightAnchor.constraint(equalToConstant: 5),

            spotCountLabel.bottomAnchor.constraint(equalTo: grabberHeader.bottomAnchor, constant: -3),
            spotCountLabel.centerXAnchor.constraint(equalTo: grabberHeader.centerXAnchor),

            sheetContent.view.topAnchor.constraint(equalTo: grabberHeader.bottomAnchor, constant: 2),
            sheetContent.view.leadingAnchor.constraint(equalTo: sheetContainer.leadingAnchor),
            sheetContent.view.trailingAnchor.constraint(equalTo: sheetContainer.trailingAnchor),
            sheetContent.view.bottomAnchor.constraint(equalTo: sheetContainer.bottomAnchor)
        ])
    }

    private func currentVisibleRadiusMeters() -> CLLocationDistance {
        let region = mapView.projection.visibleRegion()
        let centerLoc = CLLocation(
            latitude: mapView.camera.target.latitude,
            longitude: mapView.camera.target.longitude
        )
        let cornerLoc = CLLocation(
            latitude: region.farLeft.latitude,
            longitude: region.farLeft.longitude
        )
        return centerLoc.distance(from: cornerLoc)
    }

    // MARK: - Sheet Gestures & Map Padding

    private func totalHeight(for detent: SheetDetent) -> CGFloat {
        detent.contentHeight + view.safeAreaInsets.bottom
    }

    @objc private func handleSheetPan(_ recognizer: UIPanGestureRecognizer) {
        let translation = recognizer.translation(in: view)
        let velocity = recognizer.velocity(in: view)

        switch recognizer.state {
        case .began:
            dragStartHeight = sheetHeightConstraint.constant
        case .changed:
            let proposed = dragStartHeight - translation.y
            let minH = totalHeight(for: .collapsed) - 12
            let maxH = totalHeight(for: .expanded) + 24
            let clamped = min(maxH, max(minH, proposed))
            sheetHeightConstraint.constant = clamped
            updateMapPadding(totalSheetHeight: clamped)
        case .ended, .cancelled:
            let projected = sheetHeightConstraint.constant - velocity.y * 0.12
            let target = nearestDetent(to: projected)
            snapSheet(to: target)
        default:
            break
        }
    }

    @objc private func handleGrabberTap() {
        snapSheet(to: currentDetent.nextOnTap)
    }

    private func nearestDetent(to height: CGFloat) -> SheetDetent {
        let candidates: [SheetDetent] = [.collapsed, .medium, .expanded]
        return candidates.min(by: {
            abs(totalHeight(for: $0) - height) < abs(totalHeight(for: $1) - height)
        }) ?? .medium
    }

    private func snapSheet(to detent: SheetDetent) {
        currentDetent = detent
        let targetHeight = totalHeight(for: detent)
        sheetHeightConstraint.constant = targetHeight
        updateMapPadding(totalSheetHeight: targetHeight)

        UIView.animate(
            withDuration: 0.32,
            delay: 0,
            usingSpringWithDamping: 0.84,
            initialSpringVelocity: 0.4,
            options: [.allowUserInteraction, .beginFromCurrentState]
        ) {
            self.view.layoutIfNeeded()
        }
    }

    private func updateMapPadding(totalSheetHeight: CGFloat) {
        guard mapView != nil else { return }
        let bannerClearance: CGFloat = viewModel.isBannerExpanded ? 128 : 54
        let topInset = view.safeAreaInsets.top + bannerClearance
        let bottomInset = totalSheetHeight + 14
        mapView.padding = UIEdgeInsets(top: topInset, left: 20, bottom: bottomInset, right: 20)
    }

    // MARK: - Observation

    private func observeMapState() {
        withObservationTracking {
            _ = viewModel.mapRevision
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.updateMapPadding(totalSheetHeight: self.totalHeight(for: self.currentDetent))
                self.renderScene()
                self.observeMapState()
            }
        }
    }

    private func observeCameraFocus() {
        withObservationTracking {
            _ = viewModel.cameraFocusRevision
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.focusCameraOnSelectedRoute()
                self.observeCameraFocus()
            }
        }
    }

    private func observeZoneFit() {
        withObservationTracking {
            _ = viewModel.zoneFitRevision
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let polygon = self.viewModel.isochrone {
                    self.fitPolygonBounds(polygon)
                }
                self.observeZoneFit()
            }
        }
    }

    private func observeBaseSearchCameraJump() {
        withObservationTracking {
            _ = viewModel.baseCameraJumpRevision
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let target = self.viewModel.basePreviewCameraTarget {
                    let camera = GMSCameraPosition.camera(withTarget: target, zoom: 14.3)
                    self.mapView.animate(to: camera)
                }
                self.observeBaseSearchCameraJump()
            }
        }
    }

    // MARK: - Map Rendering

    private func renderScene() {
        activeOverlays.forEach { $0.map = nil }
        activeOverlays.removeAll()

        spotCountLabel.text = viewModel.isSelectingBaseStation
            ? "地図またはリストから出発拠点ポートを選択"
            : "160円圏内・返却枠あり厳選スポット \(viewModel.spots.count)件"

        if viewModel.isSelectingBaseStation {
            for station in viewModel.baseSwitchCandidates {
                let marker = GMSMarker(position: station.coordinate)
                marker.icon = makeBadgeIcon(
                    text: "\(station.bikesAvailable)",
                    fill: station.rentStockHealth == .criticalLow ? AppColors.stockWarningUI : AppColors.stockSafeUI,
                    size: CGSize(width: 28, height: 28)
                )
                marker.groundAnchor = CGPoint(x: 0.5, y: 0.5)
                marker.userData = MarkerPayload.candidateBase(station)
                marker.map = mapView
                activeOverlays.append(marker)
            }
            return
        }

        if let polygon = viewModel.isochrone {
            drawOuterMaskAndBoundary(polygon: polygon)
        }

        if let route = viewModel.selectedRouteGeometry {
            drawCyclingSolidPolyline(coordinates: route.rideToReturnPort.coordinates)
            drawWalkDashedPolyline(coordinates: route.walkToSpot.coordinates)
        }

        if let base = viewModel.baseStation {
            let baseMarker = GMSMarker(position: base.coordinate)
            baseMarker.icon = makeBadgeIcon(
                text: "拠点",
                fill: AppColors.textPrimaryUI,
                size: CGSize(width: 44, height: 26)
            )
            baseMarker.groundAnchor = CGPoint(x: 0.5, y: 0.5)
            baseMarker.zIndex = 20
            baseMarker.map = mapView
            activeOverlays.append(baseMarker)
        }

        let showNamePills = viewModel.spots.count <= 20
        for spot in viewModel.spots {
            let isSelected = spot.id == viewModel.selectedSpotID
            let marker = GMSMarker(position: spot.coordinate)
            if isSelected {
                marker.icon = makeSelectedTeardropPin(for: spot.category)
                marker.groundAnchor = CGPoint(x: 0.5, y: 0.95)
                marker.zIndex = 24
            } else if showNamePills {
                marker.icon = makeLabeledSpotPill(
                    title: spot.shortMapLabel,
                    category: spot.category
                )
                marker.groundAnchor = CGPoint(x: 0.5, y: 0.5)
                marker.zIndex = 10
            } else {
                marker.icon = makeUnselectedSpotDot(for: spot.category)
                marker.groundAnchor = CGPoint(x: 0.5, y: 0.5)
                marker.zIndex = 8
            }
            marker.userData = MarkerPayload.spot(spot.id)
            marker.map = mapView
            activeOverlays.append(marker)
        }

        if let selected = viewModel.selectedSpot {
            let port = selected.nearestReturnStation
            let portFill = port.returnStockHealth == .criticalLow
                ? AppColors.stockWarningUI
                : AppColors.stockSafeUI

            let portMarker = GMSMarker(position: port.coordinate)
            portMarker.icon = makeBadgeIcon(
                text: "返\(port.docksAvailable)",
                fill: portFill,
                size: CGSize(width: 44, height: 26)
            )
            portMarker.groundAnchor = CGPoint(x: 0.5, y: 0.5)
            portMarker.zIndex = 21
            portMarker.map = mapView
            activeOverlays.append(portMarker)
        }
    }

    private func drawCyclingSolidPolyline(coordinates: [CLLocationCoordinate2D]) {
        guard coordinates.count >= 2 else { return }
        let path = GMSMutablePath()
        coordinates.forEach { path.add($0) }

        let polyline = GMSPolyline(path: path)
        polyline.strokeWidth = 6.0
        polyline.strokeColor = AppColors.routeCyclingUI
        polyline.zIndex = 14
        polyline.map = mapView
        activeOverlays.append(polyline)
    }

    private func drawWalkDashedPolyline(coordinates: [CLLocationCoordinate2D]) {
        guard coordinates.count >= 2 else { return }
        let path = GMSMutablePath()
        coordinates.forEach { path.add($0) }

        let polyline = GMSPolyline(path: path)
        polyline.strokeWidth = 4.5
        polyline.spans = GMSStyleSpans(
            path,
            [.solidColor(AppColors.routeWalkingUI), .solidColor(.clear)],
            [10, 8],
            .rhumb
        )
        polyline.zIndex = 15
        polyline.map = mapView
        activeOverlays.append(polyline)
    }

    private func drawOuterMaskAndBoundary(polygon: IsochronePolygon) {
        guard polygon.ring.count >= 3 else { return }

        let worldOuter = GMSMutablePath()
        worldOuter.add(CLLocationCoordinate2D(latitude: 20.0, longitude: 120.0))
        worldOuter.add(CLLocationCoordinate2D(latitude: 20.0, longitude: 155.0))
        worldOuter.add(CLLocationCoordinate2D(latitude: 50.0, longitude: 155.0))
        worldOuter.add(CLLocationCoordinate2D(latitude: 50.0, longitude: 120.0))

        let holePath = GMSMutablePath()
        polygon.ring.forEach { holePath.add($0) }

        let maskPolygon = GMSPolygon(path: worldOuter)
        maskPolygon.holes = [holePath]
        maskPolygon.fillColor = AppColors.mapOuterMaskUI
        maskPolygon.strokeWidth = 0
        maskPolygon.isTappable = false
        maskPolygon.zIndex = 1
        maskPolygon.map = mapView
        activeOverlays.append(maskPolygon)

        let borderPath = GMSMutablePath()
        polygon.ring.forEach { borderPath.add($0) }
        if let first = polygon.ring.first {
            borderPath.add(first)
        }
        let borderLine = GMSPolyline(path: borderPath)
        borderLine.strokeColor = AppColors.isochroneStrokeUI
        borderLine.strokeWidth = 2.5
        borderLine.zIndex = 3
        borderLine.map = mapView
        activeOverlays.append(borderLine)
    }

    private func fitPolygonBounds(_ polygon: IsochronePolygon) {
        updateMapPadding(totalSheetHeight: totalHeight(for: currentDetent))
        let minCoord = CLLocationCoordinate2D(
            latitude: polygon.boundingBox.minLat,
            longitude: polygon.boundingBox.minLon
        )
        let maxCoord = CLLocationCoordinate2D(
            latitude: polygon.boundingBox.maxLat,
            longitude: polygon.boundingBox.maxLon
        )
        let bounds = GMSCoordinateBounds(coordinate: minCoord, coordinate: maxCoord)
        mapView.animate(with: GMSCameraUpdate.fit(bounds, withPadding: 22))
    }

    private func focusCameraOnSelectedRoute() {
        guard let selected = viewModel.selectedSpot else { return }
        if currentDetent == .expanded {
            snapSheet(to: .medium)
        }
        updateMapPadding(totalSheetHeight: totalHeight(for: currentDetent))

        var bounds = GMSCoordinateBounds(
            coordinate: selected.coordinate,
            coordinate: selected.nearestReturnStation.coordinate
        )
        if let base = viewModel.baseStation {
            bounds = bounds.includingCoordinate(base.coordinate)
        }
        if let route = viewModel.selectedRouteGeometry {
            for coord in route.rideToReturnPort.coordinates {
                bounds = bounds.includingCoordinate(coord)
            }
            for coord in route.walkToSpot.coordinates {
                bounds = bounds.includingCoordinate(coord)
            }
        }
        mapView.animate(with: GMSCameraUpdate.fit(bounds, withPadding: 54))
    }

    // MARK: - GMSMapViewDelegate

    func mapView(_ mapView: GMSMapView, didTapAt coordinate: CLLocationCoordinate2D) {
        view.endEditing(true)
        viewModel.collapseBannerIfNeeded()
        viewModel.clearSpotSelection(fitZone: false)
    }

    func mapView(_ mapView: GMSMapView, didTap marker: GMSMarker) -> Bool {
        view.endEditing(true)
        guard let payload = marker.userData as? MarkerPayload else { return true }
        switch payload {
        case .spot(let spotID):
            if currentDetent == .collapsed {
                snapSheet(to: .medium)
            }
            viewModel.selectSpotByID(spotID, scrollList: true)
            return true
        case .candidateBase(let station):
            Task {
                await viewModel.setBaseStation(station)
            }
            return true
        }
    }

    func mapView(_ mapView: GMSMapView, idleAt position: GMSCameraPosition) {
        guard viewModel.isSelectingBaseStation else { return }
        let radius = currentVisibleRadiusMeters()
        Task {
            await viewModel.refreshBaseCandidates(
                near: position.target,
                visibleRadiusMeters: radius
            )
        }
    }

    // MARK: - Marker Graphics

    private func makeLabeledSpotPill(title: String, category: ExploreCategory) -> UIImage {
        let dotColor = AppColors.categoryUIColor(category)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 10.5, weight: .bold),
            .foregroundColor: AppColors.textPrimaryUI
        ]
        let text = NSAttributedString(string: title, attributes: attrs)
        let textSize = text.size()

        let height: CGFloat = 24
        let horizontalPad: CGFloat = 8
        let dotSize: CGFloat = 7
        let spacing: CGFloat = 5
        let width = ceil(horizontalPad + dotSize + spacing + textSize.width + horizontalPad)
        let canvasSize = CGSize(width: width + 4, height: height + 4)

        let renderer = UIGraphicsImageRenderer(size: canvasSize)
        return renderer.image { ctx in
            let cg = ctx.cgContext
            let pillRect = CGRect(x: 2, y: 1.5, width: width, height: height - 2)
            let pillPath = UIBezierPath(roundedRect: pillRect, cornerRadius: pillRect.height / 2)

            cg.saveGState()
            cg.setShadow(
                offset: CGSize(width: 0, height: 1.5),
                blur: 3,
                color: UIColor.black.withAlphaComponent(0.14).cgColor
            )
            AppColors.surfacePrimaryUI.setFill()
            pillPath.fill()
            cg.restoreGState()

            AppColors.borderSubtleUI.setStroke()
            pillPath.lineWidth = 1.0
            pillPath.stroke()

            let dotRect = CGRect(
                x: pillRect.minX + horizontalPad,
                y: pillRect.midY - dotSize / 2,
                width: dotSize,
                height: dotSize
            )
            dotColor.setFill()
            UIBezierPath(ovalIn: dotRect).fill()

            let textOrigin = CGPoint(
                x: dotRect.maxX + spacing,
                y: pillRect.midY - textSize.height / 2
            )
            text.draw(at: textOrigin)
        }
    }

    private func makeUnselectedSpotDot(for category: ExploreCategory) -> UIImage {
        let size = CGSize(width: 18, height: 18)
        let fill = AppColors.categoryUIColor(category)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { _ in
            let rect = CGRect(origin: .zero, size: size).insetBy(dx: 2, dy: 2)
            let oval = UIBezierPath(ovalIn: rect)
            fill.setFill()
            oval.fill()
            UIColor.white.setStroke()
            oval.lineWidth = 2.0
            oval.stroke()
        }
    }

    private func makeSelectedTeardropPin(for category: ExploreCategory) -> UIImage {
        let size = CGSize(width: 40, height: 48)
        let pinColor = AppColors.categoryUIColor(category)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { ctx in
            let cgContext = ctx.cgContext
            let center = CGPoint(x: 20, y: 18)
            let radius: CGFloat = 15.5
            let alpha: CGFloat = 0.62

            let rightTangent = CGPoint(
                x: center.x + radius * cos(alpha),
                y: center.y + radius * sin(alpha)
            )
            let leftTangent = CGPoint(
                x: center.x - radius * cos(alpha),
                y: center.y + radius * sin(alpha)
            )

            let pinPath = UIBezierPath()
            pinPath.addArc(
                withCenter: center,
                radius: radius,
                startAngle: .pi - alpha,
                endAngle: alpha,
                clockwise: true
            )
            pinPath.addQuadCurve(
                to: CGPoint(x: 21.1, y: 43.8),
                controlPoint: CGPoint(x: rightTangent.x - 4.8, y: 35.6)
            )
            pinPath.addQuadCurve(
                to: CGPoint(x: 18.9, y: 43.8),
                controlPoint: CGPoint(x: 20.0, y: 45.6)
            )
            pinPath.addQuadCurve(
                to: leftTangent,
                controlPoint: CGPoint(x: leftTangent.x + 4.8, y: 35.6)
            )
            pinPath.close()

            cgContext.saveGState()
            cgContext.setShadow(
                offset: CGSize(width: 0, height: 2),
                blur: 4,
                color: UIColor.black.withAlphaComponent(0.24).cgColor
            )
            pinColor.setFill()
            pinPath.fill()
            cgContext.restoreGState()

            UIColor.white.setStroke()
            pinPath.lineWidth = 2.0
            pinPath.stroke()

            let innerRadius: CGFloat = 11.2
            let innerRect = CGRect(
                x: center.x - innerRadius,
                y: center.y - innerRadius,
                width: innerRadius * 2,
                height: innerRadius * 2
            )
            UIColor.white.setFill()
            UIBezierPath(ovalIn: innerRect).fill()

            if category.usesFilledToriiSilhouette {
                drawFilledToriiGlyph(center: center, fill: pinColor)
            } else {
                let config = UIImage.SymbolConfiguration(pointSize: 12, weight: .bold)
                if let symbol = UIImage(systemName: category.iconName, withConfiguration: config)?
                    .withTintColor(pinColor, renderingMode: .alwaysOriginal) {
                    let symSize = symbol.size
                    let origin = CGPoint(
                        x: center.x - symSize.width / 2,
                        y: center.y - symSize.height / 2
                    )
                    symbol.draw(at: origin)
                }
            }
        }
    }

    private func drawFilledToriiGlyph(center: CGPoint, fill: UIColor) {
        fill.setFill()
        let box = CGRect(x: center.x - 6.5, y: center.y - 6.2, width: 13.0, height: 12.4)
        let ox = box.minX
        let oy = box.minY
        let w = box.width
        let h = box.height

        UIBezierPath(
            roundedRect: CGRect(x: ox + w * 0.05, y: oy + h * 0.12, width: w * 0.90, height: h * 0.15),
            cornerRadius: 0.8
        ).fill()

        UIBezierPath(
            roundedRect: CGRect(x: ox + w * 0.14, y: oy + h * 0.39, width: w * 0.72, height: h * 0.12),
            cornerRadius: 0.6
        ).fill()

        UIBezierPath(
            rect: CGRect(x: ox + w * 0.44, y: oy + h * 0.24, width: w * 0.12, height: h * 0.18)
        ).fill()

        UIBezierPath(
            roundedRect: CGRect(x: ox + w * 0.22, y: oy + h * 0.24, width: w * 0.14, height: h * 0.68),
            cornerRadius: 0.6
        ).fill()

        UIBezierPath(
            roundedRect: CGRect(x: ox + w * 0.64, y: oy + h * 0.24, width: w * 0.14, height: h * 0.68),
            cornerRadius: 0.6
        ).fill()
    }

    private func makeBadgeIcon(text: String, fill: UIColor, size: CGSize) -> UIImage {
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
                .font: UIFont.systemFont(ofSize: 10.5, weight: .bold),
                .foregroundColor: UIColor.white
            ]
            let str = NSAttributedString(string: text, attributes: attrs)
            let s = str.size()
            str.draw(at: CGPoint(x: (size.width - s.width) / 2, y: (size.height - s.height) / 2))
        }
    }
}
