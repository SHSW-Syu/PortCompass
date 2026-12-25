import CoreLocation
import Foundation
import Observation

struct BaseAreaPreset: Identifiable, Sendable {
    let id: String
    let title: String
    let coordinate: CLLocationCoordinate2D

    static let presets: [BaseAreaPreset] = [
        BaseAreaPreset(id: "otsuka", title: "大塚", coordinate: .init(latitude: 35.7356, longitude: 139.7250)),
        BaseAreaPreset(id: "ueno", title: "上野", coordinate: .init(latitude: 35.7138, longitude: 139.7773)),
        BaseAreaPreset(id: "shinjuku", title: "新宿", coordinate: .init(latitude: 35.6909, longitude: 139.7003)),
        BaseAreaPreset(id: "yokohama", title: "横浜", coordinate: .init(latitude: 35.4550, longitude: 139.6315)),
        BaseAreaPreset(id: "nagoya", title: "名古屋", coordinate: .init(latitude: 35.1709, longitude: 136.8815)),
        BaseAreaPreset(id: "kyoto", title: "京都", coordinate: .init(latitude: 35.0037, longitude: 135.7681)),
        BaseAreaPreset(id: "osaka", title: "大阪", coordinate: .init(latitude: 34.6937, longitude: 135.5023)),
        BaseAreaPreset(id: "fukuoka", title: "福岡", coordinate: .init(latitude: 33.5902, longitude: 130.4017)),
        BaseAreaPreset(id: "sapporo", title: "札幌", coordinate: .init(latitude: 43.0618, longitude: 141.3545))
    ]
}

@MainActor
@Observable
final class ExploreViewModel {
    let safeRangeSeconds: Int = 1320
    let defaultAnchor = CLLocationCoordinate2D(latitude: 35.735646, longitude: 139.724952)
    private let preferredBaseStationName = "ガリシア大塚"

    private(set) var baseStation: Station?
    /// 地図上へ均等描画する候補ポート群
    private(set) var baseSwitchCandidates: [Station] = []
    /// ボトムシートのリストに表示する候補ポート群（検索結果または画面中心付近）
    private(set) var basePickerListStations: [Station] = []
    private(set) var isSelectingBaseStation: Bool = false
    private(set) var isBannerExpanded: Bool = false
    var baseSearchText: String = ""

    private(set) var selectedCategories: Set<ExploreCategory> = Set(ExploreCategory.allCases)
    private(set) var isochrone: IsochronePolygon?
    private(set) var spots: [ExploreSpot] = []
    private(set) var selectedSpotID: String?
    private(set) var selectedRouteGeometry: TwoLegExploreGeometry?

    private(set) var isLoading: Bool = false
    private(set) var errorMessage: String?
    private(set) var mapRevision: Int = 0
    private(set) var cameraFocusRevision: Int = 0
    private(set) var zoneFitRevision: Int = 0
    private(set) var listScrollRevision: Int = 0
    private(set) var basePreviewCameraTarget: CLLocationCoordinate2D?
    private(set) var baseCameraJumpRevision: Int = 0

    private let gbfsRepository: GBFSRepositoryProtocol
    private let isochroneRepository: IsochroneRepositoryProtocol
    private let routingRepository: RoutingRepositoryProtocol
    private let poiService: ExplorePOISearching
    private let polygonFilter: GeoPolygonFilter

    private var cachedSpotsByCategory: [ExploreCategory: [ExploreSpot]] = [:]
    private var cachedRoutesByKey: [String: TwoLegExploreGeometry] = [:]
    private var routeFetchTask: Task<Void, Never>?

    var selectedSpot: ExploreSpot? {
        spots.first { $0.id == selectedSpotID }
    }

    init(
        gbfsRepository: GBFSRepositoryProtocol,
        isochroneRepository: IsochroneRepositoryProtocol = IsochroneRepository(),
        routingRepository: RoutingRepositoryProtocol = RoutingRepository(),
        poiService: ExplorePOISearching = CompositeExploreSpotService(),
        polygonFilter: GeoPolygonFilter = GeoPolygonFilter()
    ) {
        self.gbfsRepository = gbfsRepository
        self.isochroneRepository = isochroneRepository
        self.routingRepository = routingRepository
        self.poiService = poiService
        self.polygonFilter = polygonFilter
    }

    func loadInitialZoneIfNeeded() async {
        guard baseStation == nil else { return }
        isLoading = true
        errorMessage = nil

        do {
            let nearby = try await gbfsRepository.fetchStations(
                near: defaultAnchor,
                radiusMeters: 1000,
                forceRefreshStatus: false
            )
            let anchorLoc = CLLocation(latitude: defaultAnchor.latitude, longitude: defaultAnchor.longitude)

            let exactPreferred = nearby.first {
                $0.isInstalled && $0.name == preferredBaseStationName
            } ?? nearby.first {
                $0.isInstalled && $0.name.contains(preferredBaseStationName)
            }

            let nearestRentable = nearby
                .filter(\.canRent)
                .min {
                    anchorLoc.distance(from: CLLocation(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude)) <
                    anchorLoc.distance(from: CLLocation(latitude: $1.coordinate.latitude, longitude: $1.coordinate.longitude))
                }

            guard let initialBase = exactPreferred ?? nearestRentable ?? nearby.first else {
                isLoading = false
                errorMessage = "拠点に設定可能なポートが見つかりませんでした。"
                return
            }

            await setBaseStation(initialBase)
        } catch {
            isLoading = false
            errorMessage = error.localizedDescription
        }
    }

    func toggleBannerExpanded() {
        guard !isSelectingBaseStation else { return }
        isBannerExpanded.toggle()
        mapRevision += 1
    }

    func collapseBannerIfNeeded() {
        guard isBannerExpanded, !isSelectingBaseStation else { return }
        isBannerExpanded = false
        mapRevision += 1
    }

    func toggleBaseSelectionMode(
        cameraCenter: CLLocationCoordinate2D,
        visibleRadiusMeters: CLLocationDistance
    ) async {
        isSelectingBaseStation.toggle()
        baseSearchText = ""
        if isSelectingBaseStation {
            isBannerExpanded = false
            await refreshBaseCandidates(near: cameraCenter, visibleRadiusMeters: visibleRadiusMeters)
        } else {
            mapRevision += 1
        }
    }

    /// 画面の可視半径に応じて候補を取得し、空間グリッド間引きで画面全域へ均等にポートを配置する
    func refreshBaseCandidates(
        near center: CLLocationCoordinate2D,
        visibleRadiusMeters: CLLocationDistance
    ) async {
        guard isSelectingBaseStation else { return }
        let clampedRadius = min(8_500, max(800, visibleRadiusMeters))
        guard let stations = try? await gbfsRepository.fetchStations(
            near: center,
            radiusMeters: clampedRadius,
            forceRefreshStatus: false
        ) else { return }

        let centerLoc = CLLocation(latitude: center.latitude, longitude: center.longitude)
        let sortedRentable = stations
            .filter(\.canRent)
            .sorted {
                centerLoc.distance(from: CLLocation(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude)) <
                centerLoc.distance(from: CLLocation(latitude: $1.coordinate.latitude, longitude: $1.coordinate.longitude))
            }

        if baseSearchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            basePickerListStations = Array(sortedRentable.prefix(30))
        }

        let cellDegrees = max(0.0009, (clampedRadius / 111_000.0) / 7.5)
        var occupiedCells = Set<String>()
        var sampledForMap: [Station] = []

        for station in sortedRentable {
            let latCell = Int(floor(station.coordinate.latitude / cellDegrees))
            let lonCell = Int(floor(station.coordinate.longitude / cellDegrees))
            let key = "\(latCell)_\(lonCell)"
            if occupiedCells.insert(key).inserted {
                sampledForMap.append(station)
                if sampledForMap.count >= 95 { break }
            }
        }

        baseSwitchCandidates = sampledForMap
        mapRevision += 1
    }

    /// 全国15,700件超のキャッシュ済みGBFSポートから名前・住所で即時検索する
    func updateBaseSearchQuery(_ query: String, cameraCenter: CLLocationCoordinate2D) async {
        baseSearchText = query
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            await refreshBaseCandidates(near: cameraCenter, visibleRadiusMeters: 3000)
            return
        }

        guard let allStations = try? await gbfsRepository.fetchStations(forceRefreshStatus: false) else {
            return
        }

        let matched = allStations.filter { station in
            guard station.canRent else { return false }
            if station.name.localizedCaseInsensitiveContains(trimmed) { return true }
            if let address = station.address, address.localizedCaseInsensitiveContains(trimmed) {
                return true
            }
            return false
        }
        basePickerListStations = Array(matched.prefix(40))
    }

    /// 駅名・地名での検索確定時に該当エリアへ地図カメラを移動して周辺ポートを展開する
    func submitBaseAreaJump() async {
        let trimmed = baseSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if let firstPort = basePickerListStations.first {
            await jumpBasePreviewCamera(to: firstPort.coordinate)
            return
        }

        let anchor = baseStation?.coordinate ?? defaultAnchor
        if let place = try? await routingRepository.searchPlace(query: trimmed, near: anchor) {
            baseSearchText = ""
            await jumpBasePreviewCamera(to: place.coordinate)
        }
    }

    func selectAreaPreset(_ preset: BaseAreaPreset) async {
        baseSearchText = ""
        await jumpBasePreviewCamera(to: preset.coordinate)
    }

    private func jumpBasePreviewCamera(to coordinate: CLLocationCoordinate2D) async {
        basePreviewCameraTarget = coordinate
        baseCameraJumpRevision += 1
        await refreshBaseCandidates(near: coordinate, visibleRadiusMeters: 2200)
    }

    func setBaseStation(_ station: Station) async {
        routeFetchTask?.cancel()
        isSelectingBaseStation = false
        isBannerExpanded = false
        baseSearchText = ""
        baseStation = station
        selectedSpotID = nil
        selectedRouteGeometry = nil
        cachedSpotsByCategory.removeAll()
        cachedRoutesByKey.removeAll()
        isLoading = true
        errorMessage = nil

        let polygon = await isochroneRepository.fetchIsochrone(
            center: station.coordinate,
            rangeSeconds: safeRangeSeconds
        )
        self.isochrone = polygon
        self.mapRevision += 1
        self.zoneFitRevision += 1

        await reloadActiveCategories()
    }

    func toggleCategory(_ category: ExploreCategory) async {
        collapseBannerIfNeeded()
        if selectedCategories.contains(category) {
            selectedCategories.remove(category)
        } else {
            selectedCategories.insert(category)
        }

        if selectedCategories.isEmpty {
            routeFetchTask?.cancel()
            spots = []
            selectedSpotID = nil
            selectedRouteGeometry = nil
            mapRevision += 1
            return
        }

        await reloadActiveCategories()
    }

    func selectSpot(_ spot: ExploreSpot) {
        collapseBannerIfNeeded()
        if selectedSpotID == spot.id {
            clearSpotSelection(fitZone: true)
            return
        }
        activateSpot(spot, shouldFocusCamera: true)
    }

    func selectSpotByID(_ spotID: String, scrollList: Bool = true) {
        guard let spot = spots.first(where: { $0.id == spotID }) else { return }
        collapseBannerIfNeeded()
        activateSpot(spot, shouldFocusCamera: true)
        if scrollList {
            listScrollRevision += 1
        }
    }

    func clearSpotSelection(fitZone: Bool = false) {
        guard selectedSpotID != nil else { return }
        routeFetchTask?.cancel()
        selectedSpotID = nil
        selectedRouteGeometry = nil
        mapRevision += 1
        if fitZone {
            zoneFitRevision += 1
        }
    }

    // MARK: - Private Helpers

    private func reloadActiveCategories() async {
        guard let base = baseStation, let polygon = isochrone else { return }

        let missingCategories = ExploreCategory.allCases.filter {
            selectedCategories.contains($0) && cachedSpotsByCategory[$0] == nil
        }

        if !missingCategories.isEmpty {
            isLoading = true
            errorMessage = nil

            do {
                let allStations = try await gbfsRepository.fetchStations(forceRefreshStatus: false)
                await withTaskGroup(of: (ExploreCategory, [ExploreSpot]).self) { group in
                    for category in missingCategories {
                        group.addTask { [poiService, polygonFilter] in
                            let rawCandidates = await poiService.searchPOIs(
                                category: category,
                                in: polygon.boundingBox
                            )
                            let filtered = polygonFilter.filterSpots(
                                candidates: rawCandidates,
                                baseCoordinate: base.coordinate,
                                polygon: polygon,
                                stations: allStations
                            )
                            return (category, filtered)
                        }
                    }

                    for await (category, categorySpots) in group {
                        cachedSpotsByCategory[category] = categorySpots
                    }
                }
            } catch {
                isLoading = false
                errorMessage = error.localizedDescription
                return
            }
        }

        rebuildCombinedSpots()
        isLoading = false

        if let activeID = selectedSpotID, !spots.contains(where: { $0.id == activeID }) {
            routeFetchTask?.cancel()
            selectedSpotID = nil
            selectedRouteGeometry = nil
        }
        mapRevision += 1
    }

    private func rebuildCombinedSpots() {
        var seenNames = Set<String>()
        var combined: [ExploreSpot] = []

        for category in ExploreCategory.allCases where selectedCategories.contains(category) {
            for spot in cachedSpotsByCategory[category] ?? [] {
                if seenNames.insert(spot.name).inserted {
                    combined.append(spot)
                }
            }
        }

        spots = combined.sorted { lhs, rhs in
            let lhsPriority = lhs.nearestReturnStation.returnStockHealth == .sufficient ? 0 : 1
            let rhsPriority = rhs.nearestReturnStation.returnStockHealth == .sufficient ? 0 : 1
            if lhsPriority != rhsPriority {
                return lhsPriority < rhsPriority
            }
            return lhs.walkToStationMeters < rhs.walkToStationMeters
        }
    }

    private func activateSpot(_ spot: ExploreSpot, shouldFocusCamera: Bool) {
        guard let base = baseStation else { return }
        routeFetchTask?.cancel()
        selectedSpotID = spot.id

        let routeKey = "\(base.id)->\(spot.id)"
        if let cachedGeometry = cachedRoutesByKey[routeKey] {
            selectedRouteGeometry = cachedGeometry
            mapRevision += 1
            if shouldFocusCamera {
                cameraFocusRevision += 1
            }
            return
        }

        selectedRouteGeometry = makeDirectPreviewGeometry(base: base.coordinate, spot: spot)
        mapRevision += 1
        if shouldFocusCamera {
            cameraFocusRevision += 1
        }

        routeFetchTask = Task { [weak self] in
            guard let self else { return }
            let geometry = await self.routingRepository.fetchExploreGeometry(
                basePort: base.coordinate,
                returnPort: spot.nearestReturnStation.coordinate,
                spot: spot.coordinate
            )
            guard !Task.isCancelled, self.selectedSpotID == spot.id else { return }

            self.cachedRoutesByKey[routeKey] = geometry
            self.selectedRouteGeometry = geometry
            self.refineSpotMetrics(spot: spot, geometry: geometry)
            self.mapRevision += 1
            if shouldFocusCamera {
                self.cameraFocusRevision += 1
            }
        }
    }

    private func makeDirectPreviewGeometry(
        base: CLLocationCoordinate2D,
        spot: ExploreSpot
    ) -> TwoLegExploreGeometry {
        let port = spot.nearestReturnStation.coordinate
        let baseLoc = CLLocation(latitude: base.latitude, longitude: base.longitude)
        let portLoc = CLLocation(latitude: port.latitude, longitude: port.longitude)

        return TwoLegExploreGeometry(
            rideToReturnPort: RouteLegGeometry(
                coordinates: [base, port],
                distanceMeters: baseLoc.distance(from: portLoc)
            ),
            walkToSpot: RouteLegGeometry(
                coordinates: [port, spot.coordinate],
                distanceMeters: spot.walkToStationMeters
            )
        )
    }

    private func refineSpotMetrics(spot: ExploreSpot, geometry: TwoLegExploreGeometry) {
        let rideSeconds = geometry.rideToReturnPort.distanceMeters / polygonFilter.cyclingSpeedMetersPerSecond
        let refinedRideMinutes = max(2, Int(ceil(rideSeconds / 60.0)))

        let updated = ExploreSpot(
            id: spot.id,
            name: spot.name,
            shortMapLabel: spot.shortMapLabel,
            category: spot.category,
            coordinate: spot.coordinate,
            subtitle: spot.subtitle,
            qualificationTag: spot.qualificationTag,
            source: spot.source,
            nearestReturnStation: spot.nearestReturnStation,
            walkToStationMeters: geometry.walkToSpot.distanceMeters,
            estimatedRideMinutes: refinedRideMinutes
        )

        if let index = spots.firstIndex(where: { $0.id == spot.id }) {
            spots[index] = updated
        }
        if var cachedList = cachedSpotsByCategory[spot.category],
           let catIndex = cachedList.firstIndex(where: { $0.id == spot.id }) {
            cachedList[catIndex] = updated
            cachedSpotsByCategory[spot.category] = cachedList
        }
    }
}
