import CoreLocation
import Foundation

struct GeoPolygonFilter: Sendable {
    let maxWalkToPortMeters: CLLocationDistance
    let urbanDetourFactor: Double
    let cyclingSpeedMetersPerSecond: Double

    init(
        maxWalkToPortMeters: CLLocationDistance = 300,
        urbanDetourFactor: Double = 1.25,
        cyclingSpeedMetersPerSecond: Double = 12.0 * 1000.0 / 3600.0
    ) {
        self.maxWalkToPortMeters = maxWalkToPortMeters
        self.urbanDetourFactor = urbanDetourFactor
        self.cyclingSpeedMetersPerSecond = cyclingSpeedMetersPerSecond
    }

    static func boundingBox(for coordinates: [CLLocationCoordinate2D]) -> GeoBoundingBox? {
        guard let first = coordinates.first else { return nil }
        var minLat = first.latitude
        var maxLat = first.latitude
        var minLon = first.longitude
        var maxLon = first.longitude

        for coord in coordinates.dropFirst() {
            minLat = min(minLat, coord.latitude)
            maxLat = max(maxLat, coord.latitude)
            minLon = min(minLon, coord.longitude)
            maxLon = max(maxLon, coord.longitude)
        }
        return GeoBoundingBox(minLat: minLat, maxLat: maxLat, minLon: minLon, maxLon: maxLon)
    }

    /// Ray Casting法による多角形内外判定（凹多角形対応）
    static func contains(_ point: CLLocationCoordinate2D, in ring: [CLLocationCoordinate2D]) -> Bool {
        guard ring.count >= 3 else { return false }
        var isInside = false
        var j = ring.count - 1

        for i in 0..<ring.count {
            let xi = ring[i].longitude
            let yi = ring[i].latitude
            let xj = ring[j].longitude
            let yj = ring[j].latitude

            let intersects = ((yi > point.latitude) != (yj > point.latitude)) &&
                (point.longitude < (xj - xi) * (point.latitude - yi) / (yj - yi) + xi)
            if intersects {
                isInside.toggle()
            }
            j = i
        }
        return isInside
    }

    /// 等時圏内かつ徒歩300m以内に返却可能ポートが存在するスポットのみを客観効率順で抽出する
    func filterSpots(
        candidates: [POICandidate],
        baseCoordinate: CLLocationCoordinate2D,
        polygon: IsochronePolygon,
        stations: [Station]
    ) -> [ExploreSpot] {
        let searchBox = polygon.boundingBox.padded(byMeters: maxWalkToPortMeters)
        let returnableStations = stations.filter {
            $0.canReturn && searchBox.contains($0.coordinate)
        }
        guard !returnableStations.isEmpty else { return [] }

        let baseLocation = CLLocation(latitude: baseCoordinate.latitude, longitude: baseCoordinate.longitude)
        var seenNames = Set<String>()
        var spots: [ExploreSpot] = []

        for candidate in candidates {
            let normalizedName = candidate.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !normalizedName.isEmpty,
                  !seenNames.contains(normalizedName),
                  polygon.boundingBox.contains(candidate.coordinate),
                  Self.contains(candidate.coordinate, in: polygon.ring) else {
                continue
            }

            let poiLocation = CLLocation(
                latitude: candidate.coordinate.latitude,
                longitude: candidate.coordinate.longitude
            )

            var bestMatch: (station: Station, distance: CLLocationDistance)?
            for station in returnableStations {
                let stLocation = CLLocation(
                    latitude: station.coordinate.latitude,
                    longitude: station.coordinate.longitude
                )
                let dist = poiLocation.distance(from: stLocation)
                if dist <= maxWalkToPortMeters {
                    if let currentBest = bestMatch {
                        if dist < currentBest.distance {
                            bestMatch = (station, dist)
                        }
                    } else {
                        bestMatch = (station, dist)
                    }
                }
            }

            guard let matched = bestMatch else { continue }
            seenNames.insert(normalizedName)

            let stationLocation = CLLocation(
                latitude: matched.station.coordinate.latitude,
                longitude: matched.station.coordinate.longitude
            )
            let rideDistance = baseLocation.distance(from: stationLocation) * urbanDetourFactor
            let rideMinutes = max(2, min(22, Int(ceil((rideDistance / cyclingSpeedMetersPerSecond) / 60.0))))

            spots.append(
                ExploreSpot(
                    id: "\(candidate.category.rawValue)_\(normalizedName)",
                    name: normalizedName,
                    shortMapLabel: candidate.shortMapLabel,
                    category: candidate.category,
                    coordinate: candidate.coordinate,
                    subtitle: candidate.subtitle,
                    qualificationTag: candidate.qualificationTag,
                    source: candidate.source,
                    nearestReturnStation: matched.station,
                    walkToStationMeters: matched.distance,
                    estimatedRideMinutes: rideMinutes
                )
            )
        }

        // 商業バイアスを排し、返却枠の余裕度とポートからの徒歩距離のみで純粋ソートする
        return spots.sorted { lhs, rhs in
            let lhsPriority = lhs.nearestReturnStation.returnStockHealth == .sufficient ? 0 : 1
            let rhsPriority = rhs.nearestReturnStation.returnStockHealth == .sufficient ? 0 : 1
            if lhsPriority != rhsPriority {
                return lhsPriority < rhsPriority
            }
            return lhs.walkToStationMeters < rhs.walkToStationMeters
        }
    }
}
