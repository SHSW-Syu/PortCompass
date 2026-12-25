import CoreLocation
import Testing
@testable import PortCompass

@Suite("等時圏Ray Casting・返却ポート空間フィルタ検証")
struct GeoPolygonFilterTests {
    // L字型の凹多角形（単純なBounding Box判定では誤判定となる形状）
    private let concaveLShapeRing: [CLLocationCoordinate2D] = [
        CLLocationCoordinate2D(latitude: 35.70, longitude: 139.70),
        CLLocationCoordinate2D(latitude: 35.74, longitude: 139.70),
        CLLocationCoordinate2D(latitude: 35.74, longitude: 139.72),
        CLLocationCoordinate2D(latitude: 35.72, longitude: 139.72),
        CLLocationCoordinate2D(latitude: 35.72, longitude: 139.74),
        CLLocationCoordinate2D(latitude: 35.70, longitude: 139.74),
        CLLocationCoordinate2D(latitude: 35.70, longitude: 139.70)
    ]

    @Test("凹多角形の内部点と切り欠き部分の外部点を正しく識別する")
    func rayCastingConcavePolygon() {
        let insidePoint = CLLocationCoordinate2D(latitude: 35.71, longitude: 139.71)
        let notchOutsidePoint = CLLocationCoordinate2D(latitude: 35.73, longitude: 139.73)
        let farOutsidePoint = CLLocationCoordinate2D(latitude: 35.76, longitude: 139.76)

        #expect(GeoPolygonFilter.contains(insidePoint, in: concaveLShapeRing) == true)
        #expect(GeoPolygonFilter.contains(notchOutsidePoint, in: concaveLShapeRing) == false)
        #expect(GeoPolygonFilter.contains(farOutsidePoint, in: concaveLShapeRing) == false)
    }

    @Test("圏内かつ徒歩300m以内に返却可能ポートがあるPOIのみ残し、残り1枠のスポットを降格する")
    func filtersByPolygonAndReturnablePortWithStockPriority() throws {
        let bbox = try #require(GeoPolygonFilter.boundingBox(for: concaveLShapeRing))
        let polygon = IsochronePolygon(
            ring: concaveLShapeRing,
            boundingBox: bbox,
            durationSeconds: 1320,
            isFallbackSample: true
        )
        let base = CLLocationCoordinate2D(latitude: 35.705, longitude: 139.705)

        let candidates = [
            POICandidate(
                name: "残り1枠ポート近くの公園",
                category: .park,
                coordinate: CLLocationCoordinate2D(latitude: 35.7100, longitude: 139.7100),
                subtitle: nil
            ),
            POICandidate(
                name: "余裕ありポート近くの公園",
                category: .park,
                coordinate: CLLocationCoordinate2D(latitude: 35.7150, longitude: 139.7100),
                subtitle: nil
            ),
            POICandidate(
                name: "満車ポートのみのスポット",
                category: .park,
                coordinate: CLLocationCoordinate2D(latitude: 35.7050, longitude: 139.7350),
                subtitle: nil
            ),
            POICandidate(
                name: "凹部圏外スポット",
                category: .park,
                coordinate: CLLocationCoordinate2D(latitude: 35.7300, longitude: 139.7300),
                subtitle: nil
            )
        ]

        let stations = [
            // 1つ目のPOIから約50mだが空き残り1枠（criticalLow）
            makeStation(id: "port_low", lat: 35.7104, lon: 139.7100, docks: 1),
            // 2つ目のPOIから約100mで空き5枠（sufficient）
            makeStation(id: "port_safe", lat: 35.7159, lon: 139.7100, docks: 5),
            // 3つ目のPOIの目の前だが満車（docks: 0）
            makeStation(id: "port_full", lat: 35.7050, lon: 139.7350, docks: 0),
            // 圏外スポットの近くにある返却可能ポート
            makeStation(id: "port_outside", lat: 35.7300, lon: 139.7300, docks: 4)
        ]

        let filter = GeoPolygonFilter(maxWalkToPortMeters: 300)
        let results = filter.filterSpots(
            candidates: candidates,
            baseCoordinate: base,
            polygon: polygon,
            stations: stations
        )

        #expect(results.count == 2)
        #expect(results[0].name == "余裕ありポート近くの公園")
        #expect(results[0].nearestReturnStation.returnStockHealth == .sufficient)
        #expect(results[1].name == "残り1枠ポート近くの公園")
        #expect(results[1].nearestReturnStation.returnStockHealth == .criticalLow)
    }

    private func makeStation(id: String, lat: Double, lon: Double, docks: Int) -> Station {
        Station(
            id: id,
            name: id,
            coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon),
            address: nil,
            capacity: 10,
            iosDeepLink: nil,
            bikesAvailable: 3,
            docksAvailable: docks,
            isInstalled: true,
            isRenting: true,
            isReturning: true,
            lastReportedDate: nil
        )
    }
}
