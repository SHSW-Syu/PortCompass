import CoreLocation
import Foundation

struct FareEstimate: Sendable, Equatable {
    let estimatedYen: Int
    /// 信号待ち等による延長課金が近い場合の警告フラグ
    let isNearNextTier: Bool
    let nextTierYen: Int?
}

struct RouteRecommendation: Identifiable, Sendable, Equatable {
    let id: String
    let pickupStation: Station
    let dropoffStation: Station

    let walkToPickupMeters: CLLocationDistance
    let rideMeters: CLLocationDistance
    let walkFromDropoffMeters: CLLocationDistance

    let walkToPickupSeconds: TimeInterval
    let rideSeconds: TimeInterval
    let walkFromDropoffSeconds: TimeInterval
    let handoffBufferSeconds: TimeInterval

    let fareEstimate: FareEstimate

    var totalDurationSeconds: TimeInterval {
        walkToPickupSeconds + rideSeconds + walkFromDropoffSeconds + handoffBufferSeconds
    }

    var totalDurationMinutes: Int {
        Int(ceil(totalDurationSeconds / 60.0))
    }

    var hasStockWarning: Bool {
        pickupStation.rentStockHealth == .criticalLow ||
        dropoffStation.returnStockHealth == .criticalLow
    }
}
