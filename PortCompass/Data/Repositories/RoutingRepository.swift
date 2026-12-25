import CoreLocation
import Foundation
import MapKit

struct PlacePoint: Sendable, Equatable {
    let name: String
    let coordinate: CLLocationCoordinate2D

    static func == (lhs: PlacePoint, rhs: PlacePoint) -> Bool {
        lhs.name == rhs.name &&
        lhs.coordinate.latitude == rhs.coordinate.latitude &&
        lhs.coordinate.longitude == rhs.coordinate.longitude
    }
}

struct AddressSuggestion: Identifiable, Sendable, Equatable {
    var id: String { "\(title)|\(subtitle)" }
    let title: String
    let subtitle: String
}

struct RouteLegGeometry: Sendable {
    let coordinates: [CLLocationCoordinate2D]
    let distanceMeters: CLLocationDistance
}

struct ThreeLegRouteGeometry: Sendable {
    let walkToPickup: RouteLegGeometry
    let ride: RouteLegGeometry
    let walkFromDropoff: RouteLegGeometry
}

struct TwoLegExploreGeometry: Sendable {
    let rideToReturnPort: RouteLegGeometry
    let walkToSpot: RouteLegGeometry
}

protocol RoutingRepositoryProtocol: Sendable {
    func searchPlace(query: String, near center: CLLocationCoordinate2D) async throws -> PlacePoint
    func fetchThreeLegGeometry(
        origin: CLLocationCoordinate2D,
        pickup: CLLocationCoordinate2D,
        dropoff: CLLocationCoordinate2D,
        destination: CLLocationCoordinate2D
    ) async -> ThreeLegRouteGeometry
    func fetchExploreGeometry(
        basePort: CLLocationCoordinate2D,
        returnPort: CLLocationCoordinate2D,
        spot: CLLocationCoordinate2D
    ) async -> TwoLegExploreGeometry
}

enum RoutingError: Error, LocalizedError {
    case placeNotFound

    var errorDescription: String? {
        switch self {
        case .placeNotFound:
            return "指定された場所が見つかりませんでした。"
        }
    }
}

struct RoutingRepository: RoutingRepositoryProtocol {
    private let fallbackDetourFactor: Double = 1.25

    func searchPlace(query: String, near center: CLLocationCoordinate2D) async throws -> PlacePoint {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.region = MKCoordinateRegion(
            center: center,
            latitudinalMeters: 20_000,
            longitudinalMeters: 20_000
        )

        let response = try await MKLocalSearch(request: request).start()
        guard let item = response.mapItems.first else {
            throw RoutingError.placeNotFound
        }
        let coordinate = item.placemark.coordinate
        let displayName = item.name ?? query
        return PlacePoint(name: displayName, coordinate: coordinate)
    }

    func fetchThreeLegGeometry(
        origin: CLLocationCoordinate2D,
        pickup: CLLocationCoordinate2D,
        dropoff: CLLocationCoordinate2D,
        destination: CLLocationCoordinate2D
    ) async -> ThreeLegRouteGeometry {
        async let walk1 = calculateStreetLeg(from: origin, to: pickup)
        async let ride = calculateStreetLeg(from: pickup, to: dropoff)
        async let walk2 = calculateStreetLeg(from: dropoff, to: destination)

        return await ThreeLegRouteGeometry(
            walkToPickup: walk1,
            ride: ride,
            walkFromDropoff: walk2
        )
    }

    func fetchExploreGeometry(
        basePort: CLLocationCoordinate2D,
        returnPort: CLLocationCoordinate2D,
        spot: CLLocationCoordinate2D
    ) async -> TwoLegExploreGeometry {
        async let ride = calculateStreetLeg(from: basePort, to: returnPort)
        async let walk = calculateStreetLeg(from: returnPort, to: spot)

        return await TwoLegExploreGeometry(
            rideToReturnPort: ride,
            walkToSpot: walk
        )
    }

    /// 自動車専用道を除外した一般道形状・距離を取得し、失敗時は直線近似へフォールバックする
    private func calculateStreetLeg(
        from start: CLLocationCoordinate2D,
        to end: CLLocationCoordinate2D
    ) async -> RouteLegGeometry {
        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: start))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: end))
        request.transportType = .walking

        if let response = try? await MKDirections(request: request).calculate(),
           let route = response.routes.first {
            let coords = route.polyline.extractedCoordinates
            if coords.count >= 2 {
                return RouteLegGeometry(coordinates: coords, distanceMeters: route.distance)
            }
        }

        let startLoc = CLLocation(latitude: start.latitude, longitude: start.longitude)
        let endLoc = CLLocation(latitude: end.latitude, longitude: end.longitude)
        let fallbackDistance = startLoc.distance(from: endLoc) * fallbackDetourFactor
        return RouteLegGeometry(coordinates: [start, end], distanceMeters: fallbackDistance)
    }
}

// MARK: - 住所サジェストサービス

@MainActor
final class AddressCompleterService {
    private let completer = MKLocalSearchCompleter()
    private let proxy = CompleterDelegateProxy()

    init(onUpdate: @escaping @Sendable ([AddressSuggestion]) -> Void) {
        completer.resultTypes = [.address, .pointOfInterest]
        completer.region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 35.7295, longitude: 139.7109),
            latitudinalMeters: 30_000,
            longitudinalMeters: 30_000
        )
        proxy.onUpdate = onUpdate
        completer.delegate = proxy
    }

    func update(query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        completer.queryFragment = trimmed
    }
}

private final class CompleterDelegateProxy: NSObject, MKLocalSearchCompleterDelegate {
    var onUpdate: (@Sendable ([AddressSuggestion]) -> Void)?

    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        let items = completer.results.prefix(5).map {
            AddressSuggestion(title: $0.title, subtitle: $0.subtitle)
        }
        onUpdate?(Array(items))
    }

    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {}
}

private extension MKPolyline {
    var extractedCoordinates: [CLLocationCoordinate2D] {
        guard pointCount > 0 else { return [] }
        var coords = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: pointCount)
        getCoordinates(&coords, range: NSRange(location: 0, length: pointCount))
        return coords
    }
}
