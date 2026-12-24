import CoreLocation
import Foundation

struct StationRecommender: Sendable {
    /// 直線距離から市街地の実走距離を近似するための迂回係数
    let urbanDetourFactor: Double
    /// 徒歩平均速度（m/s、時速約4.8km）
    let walkingSpeedMetersPerSecond: Double
    /// 都心における電動アシスト自転車の信号待ち込み平均速度（m/s、時速12.0km）
    let cyclingSpeedMetersPerSecond: Double
    /// 貸出・返却操作のバッファ時間（秒）
    let handoffBufferSeconds: TimeInterval
    let maxWalkRadiusMeters: CLLocationDistance
    let candidatesPerEnd: Int
    let maxResults: Int
    let fareCalculator: FareCalculator

    init(
        urbanDetourFactor: Double = 1.25,
        walkingSpeedMetersPerSecond: Double = 4.8 * 1000.0 / 3600.0,
        cyclingSpeedMetersPerSecond: Double = 12.0 * 1000.0 / 3600.0,
        handoffBufferSeconds: TimeInterval = 120,
        maxWalkRadiusMeters: CLLocationDistance = 800,
        candidatesPerEnd: Int = 3,
        maxResults: Int = 3,
        fareCalculator: FareCalculator = FareCalculator()
    ) {
        self.urbanDetourFactor = urbanDetourFactor
        self.walkingSpeedMetersPerSecond = walkingSpeedMetersPerSecond
        self.cyclingSpeedMetersPerSecond = cyclingSpeedMetersPerSecond
        self.handoffBufferSeconds = handoffBufferSeconds
        self.maxWalkRadiusMeters = maxWalkRadiusMeters
        self.candidatesPerEnd = candidatesPerEnd
        self.maxResults = maxResults
        self.fareCalculator = fareCalculator
    }

    func recommend(
        from origin: CLLocationCoordinate2D,
        to destination: CLLocationCoordinate2D,
        stations: [Station]
    ) -> [RouteRecommendation] {
        let originLocation = CLLocation(latitude: origin.latitude, longitude: origin.longitude)
        let destinationLocation = CLLocation(latitude: destination.latitude, longitude: destination.longitude)

        let pickupCandidates = stations
            .filter(\.canRent)
            .compactMap { station -> (station: Station, distance: CLLocationDistance)? in
                let distance = originLocation.distance(from: station.location)
                return distance <= maxWalkRadiusMeters ? (station, distance) : nil
            }
            .sorted { $0.distance < $1.distance }
            .prefix(candidatesPerEnd)

        let dropoffCandidates = stations
            .filter(\.canReturn)
            .compactMap { station -> (station: Station, distance: CLLocationDistance)? in
                let distance = destinationLocation.distance(from: station.location)
                return distance <= maxWalkRadiusMeters ? (station, distance) : nil
            }
            .sorted { $0.distance < $1.distance }
            .prefix(candidatesPerEnd)

        var results: [RouteRecommendation] = []

        for pickup in pickupCandidates {
            for dropoff in dropoffCandidates where pickup.station.id != dropoff.station.id {
                let walkToPickup = pickup.distance * urbanDetourFactor
                let rideDistance = pickup.station.location.distance(from: dropoff.station.location) * urbanDetourFactor
                let walkFromDropoff = dropoff.distance * urbanDetourFactor

                let recommendation = makeRecommendation(
                    pickup: pickup.station,
                    dropoff: dropoff.station,
                    walkToPickupMeters: walkToPickup,
                    rideMeters: rideDistance,
                    walkFromDropoffMeters: walkFromDropoff
                )
                results.append(recommendation)
            }
        }

        return Array(
            results
                .sorted { $0.totalDurationSeconds < $1.totalDurationSeconds }
                .prefix(maxResults)
        )
    }

    /// 経路探索APIから取得した実測距離を用いて所要時間と料金を再計算する
    func makeRecommendation(
        pickup: Station,
        dropoff: Station,
        walkToPickupMeters: CLLocationDistance,
        rideMeters: CLLocationDistance,
        walkFromDropoffMeters: CLLocationDistance
    ) -> RouteRecommendation {
        let walkToPickupSeconds = walkToPickupMeters / walkingSpeedMetersPerSecond
        let rideSeconds = rideMeters / cyclingSpeedMetersPerSecond
        let walkFromDropoffSeconds = walkFromDropoffMeters / walkingSpeedMetersPerSecond
        let fare = fareCalculator.estimate(rideDurationSeconds: rideSeconds)

        return RouteRecommendation(
            id: "\(pickup.id)->\(dropoff.id)",
            pickupStation: pickup,
            dropoffStation: dropoff,
            walkToPickupMeters: walkToPickupMeters,
            rideMeters: rideMeters,
            walkFromDropoffMeters: walkFromDropoffMeters,
            walkToPickupSeconds: walkToPickupSeconds,
            rideSeconds: rideSeconds,
            walkFromDropoffSeconds: walkFromDropoffSeconds,
            handoffBufferSeconds: handoffBufferSeconds,
            fareEstimate: fare
        )
    }
}

private extension Station {
    var location: CLLocation {
        CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }
}
