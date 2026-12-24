import CoreLocation
import Foundation
import Observation

enum SearchFieldFocus: Sendable, Equatable {
    case origin
    case destination
}

struct DemoRoutePreset: Identifiable, Sendable {
    let id: String
    let title: String
    let origin: PlacePoint
    let destination: PlacePoint

    static let presets: [DemoRoutePreset] = [
        DemoRoutePreset(
            id: "otsuka_ikebukuro",
            title: "大塚駅 → 池袋駅",
            origin: PlacePoint(
                name: "大塚駅",
                coordinate: CLLocationCoordinate2D(latitude: 35.7314, longitude: 139.7287)
            ),
            destination: PlacePoint(
                name: "池袋駅東口",
                coordinate: CLLocationCoordinate2D(latitude: 35.7295, longitude: 139.7109)
            )
        ),
        DemoRoutePreset(
            id: "ueno_akihabara",
            title: "上野駅 → 秋葉原駅",
            origin: PlacePoint(
                name: "上野駅",
                coordinate: CLLocationCoordinate2D(latitude: 35.7141, longitude: 139.7774)
            ),
            destination: PlacePoint(
                name: "秋葉原駅",
                coordinate: CLLocationCoordinate2D(latitude: 35.6984, longitude: 139.7731)
            )
        )
    ]
}

@MainActor
@Observable
final class SmartRouteViewModel {
    var originText: String = ""
    var destinationText: String = ""
    var activeField: SearchFieldFocus?
    var suggestions: [AddressSuggestion] = []

    private(set) var originPoint: PlacePoint?
    private(set) var destinationPoint: PlacePoint?
    private(set) var nearbyStations: [Station] = []
    private(set) var recommendations: [RouteRecommendation] = []
    private(set) var selectedRecommendationID: String?
    private(set) var selectedGeometry: ThreeLegRouteGeometry?

    private(set) var isLoading: Bool = false
    private(set) var errorMessage: String?
    /// UIKit側の地図描画更新トリガー
    private(set) var mapRevision: Int = 0

    let defaultCenter = CLLocationCoordinate2D(latitude: 35.7305, longitude: 139.7198)

    private let gbfsRepository: GBFSRepositoryProtocol
    private let routingRepository: RoutingRepositoryProtocol
    private let recommender: StationRecommender
    private var completerService: AddressCompleterService?

    var selectedRecommendation: RouteRecommendation? {
        recommendations.first { $0.id == selectedRecommendationID }
    }

    init(
        gbfsRepository: GBFSRepositoryProtocol,
        routingRepository: RoutingRepositoryProtocol = RoutingRepository(),
        recommender: StationRecommender = StationRecommender()
    ) {
        self.gbfsRepository = gbfsRepository
        self.routingRepository = routingRepository
        self.recommender = recommender

        self.completerService = AddressCompleterService { [weak self] items in
            Task { @MainActor [weak self] in
                guard let self, self.activeField != nil else { return }
                self.suggestions = items
            }
        }
    }

    func loadInitialStations() async {
        await refreshViewportStations(center: defaultCenter)
    }

    /// 地図中心周辺のポートのみ抽出し、全国15,000件の一括描画によるフレーム落ちを防ぐ
    func refreshViewportStations(center: CLLocationCoordinate2D) async {
        do {
            let stations = try await gbfsRepository.fetchStations(
                near: center,
                radiusMeters: 1200,
                forceRefreshStatus: false
            )
            self.nearbyStations = Array(stations.prefix(80))
            self.mapRevision += 1
        } catch {
            if recommendations.isEmpty {
                self.errorMessage = error.localizedDescription
            }
        }
    }

    func onQueryChanged(text: String, field: SearchFieldFocus) {
        activeField = field
        if field == .origin {
            originText = text
        } else {
            destinationText = text
        }

        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            suggestions = []
        } else {
            completerService?.update(query: text)
        }
    }

    func selectSuggestion(_ suggestion: AddressSuggestion) async {
        guard let field = activeField else { return }
        let fullQuery = suggestion.subtitle.isEmpty
            ? suggestion.title
            : "\(suggestion.title) \(suggestion.subtitle)"

        activeField = nil
        suggestions = []

        do {
            let point = try await routingRepository.searchPlace(query: fullQuery, near: defaultCenter)
            if field == .origin {
                originPoint = point
                originText = suggestion.title
            } else {
                destinationPoint = point
                destinationText = suggestion.title
            }
            if originPoint != nil, destinationPoint != nil {
                await searchRoutes(forceRefresh: false)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func applyPreset(_ preset: DemoRoutePreset) async {
        activeField = nil
        suggestions = []
        originPoint = preset.origin
        destinationPoint = preset.destination
        originText = preset.origin.name
        destinationText = preset.destination.name
        await searchRoutes(forceRefresh: false)
    }

    func swapEndpoints() async {
        guard originPoint != nil || destinationPoint != nil else { return }
        swap(&originPoint, &destinationPoint)
        swap(&originText, &destinationText)
        if originPoint != nil, destinationPoint != nil {
            await searchRoutes(forceRefresh: false)
        }
    }

    func submitManualSearch(forceRefresh: Bool = false) async {
        activeField = nil
        suggestions = []
        isLoading = true
        errorMessage = nil

        do {
            if originPoint == nil || originPoint?.name != originText {
                let trimmedOrigin = originText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmedOrigin.isEmpty else {
                    isLoading = false
                    return
                }
                originPoint = try await routingRepository.searchPlace(query: trimmedOrigin, near: defaultCenter)
            }

            if destinationPoint == nil || destinationPoint?.name != destinationText {
                let trimmedDest = destinationText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmedDest.isEmpty else {
                    isLoading = false
                    return
                }
                destinationPoint = try await routingRepository.searchPlace(query: trimmedDest, near: defaultCenter)
            }

            await searchRoutes(forceRefresh: forceRefresh)
        } catch {
            isLoading = false
            errorMessage = error.localizedDescription
        }
    }

    func searchRoutes(forceRefresh: Bool) async {
        guard let origin = originPoint, let destination = destinationPoint else { return }
        isLoading = true
        errorMessage = nil

        do {
            let allStations = try await gbfsRepository.fetchStations(forceRefreshStatus: forceRefresh)
            let coarseCandidates = recommender.recommend(
                from: origin.coordinate,
                to: destination.coordinate,
                stations: allStations
            )

            guard !coarseCandidates.isEmpty else {
                recommendations = []
                selectedRecommendationID = nil
                selectedGeometry = nil
                errorMessage = "周辺に利用可能な貸出・返却ポートが見つかりませんでした。"
                isLoading = false
                mapRevision += 1
                return
            }

            // 第1候補は実道路ルートを取得して距離・料金を精緻化する
            var refined = coarseCandidates
            let first = coarseCandidates[0]
            let geometry = await routingRepository.fetchThreeLegGeometry(
                origin: origin.coordinate,
                pickup: first.pickupStation.coordinate,
                dropoff: first.dropoffStation.coordinate,
                destination: destination.coordinate
            )
            refined[0] = recommender.makeRecommendation(
                pickup: first.pickupStation,
                dropoff: first.dropoffStation,
                walkToPickupMeters: geometry.walkToPickup.distanceMeters,
                rideMeters: geometry.ride.distanceMeters,
                walkFromDropoffMeters: geometry.walkFromDropoff.distanceMeters
            )

            recommendations = refined
            selectedRecommendationID = refined[0].id
            selectedGeometry = geometry
            isLoading = false
            mapRevision += 1
        } catch {
            isLoading = false
            errorMessage = error.localizedDescription
        }
    }

    func selectRecommendation(_ item: RouteRecommendation) async {
        guard let origin = originPoint, let destination = destinationPoint else { return }
        selectedRecommendationID = item.id

        let geometry = await routingRepository.fetchThreeLegGeometry(
            origin: origin.coordinate,
            pickup: item.pickupStation.coordinate,
            dropoff: item.dropoffStation.coordinate,
            destination: destination.coordinate
        )

        if let index = recommendations.firstIndex(where: { $0.id == item.id }) {
            recommendations[index] = recommender.makeRecommendation(
                pickup: item.pickupStation,
                dropoff: item.dropoffStation,
                walkToPickupMeters: geometry.walkToPickup.distanceMeters,
                rideMeters: geometry.ride.distanceMeters,
                walkFromDropoffMeters: geometry.walkFromDropoff.distanceMeters
            )
        }

        selectedGeometry = geometry
        mapRevision += 1
    }
}
