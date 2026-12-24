import CoreLocation
import Testing
@testable import PortCompass

@Suite("借返ポート推奨ロジック検証")
struct StationRecommenderTests {
    private let recommender = StationRecommender()

    // 大塚駅付近（起点）と池袋駅付近（終点）
    private let origin = CLLocationCoordinate2D(latitude: 35.7314, longitude: 139.7287)
    private let destination = CLLocationCoordinate2D(latitude: 35.7295, longitude: 139.7109)

    @Test("貸出不可・返却不可・未設置ポートを除外し、総所要時間昇順で推奨案を返す")
    func filtersUnavailableAndSortsByDuration() {
        let stations = [
            makeStation(id: "no_bikes", lat: 35.7315, lon: 139.7286, bikes: 0, docks: 5),
            makeStation(id: "not_renting", lat: 35.7315, lon: 139.7285, bikes: 5, docks: 5, isRenting: false),
            makeStation(id: "pickup_near", lat: 35.7316, lon: 139.7280, bikes: 1, docks: 3),
            makeStation(id: "pickup_far", lat: 35.7330, lon: 139.7250, bikes: 4, docks: 3),
            makeStation(id: "full_dock", lat: 35.7296, lon: 139.7110, bikes: 5, docks: 0),
            makeStation(id: "dropoff_near", lat: 35.7294, lon: 139.7115, bikes: 2, docks: 4)
        ]

        let results = recommender.recommend(from: origin, to: destination, stations: stations)

        #expect(results.count == 2)
        #expect(results.first?.pickupStation.id == "pickup_near")
        #expect(results.first?.dropoffStation.id == "dropoff_near")
        #expect(results.first?.hasStockWarning == true)
        #expect(results.last?.hasStockWarning == false)
    }

    @Test("同一ポートでの借返組み合わせは除外される")
    func excludesSamePickupAndDropoffStation() {
        let onlyOneStation = [
            makeStation(id: "same_port", lat: 35.7305, lon: 139.7200, bikes: 3, docks: 3)
        ]

        let results = recommender.recommend(from: origin, to: origin, stations: onlyOneStation)
        #expect(results.isEmpty)
    }

    private func makeStation(
        id: String,
        lat: Double,
        lon: Double,
        bikes: Int,
        docks: Int,
        isInstalled: Bool = true,
        isRenting: Bool = true,
        isReturning: Bool = true
    ) -> Station {
        Station(
            id: id,
            name: id,
            coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon),
            address: nil,
            capacity: bikes + docks,
            iosDeepLink: nil,
            bikesAvailable: bikes,
            docksAvailable: docks,
            isInstalled: isInstalled,
            isRenting: isRenting,
            isReturning: isReturning,
            lastReportedDate: nil
        )
    }
}
