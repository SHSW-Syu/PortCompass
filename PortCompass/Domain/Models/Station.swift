import CoreLocation
import Foundation

enum StockHealth: Sendable, Equatable {
    case unavailable
    case criticalLow
    case sufficient
}

struct Station: Identifiable, Sendable, Equatable {
    let id: String
    let name: String
    let coordinate: CLLocationCoordinate2D
    let address: String?
    let capacity: Int?
    let iosDeepLink: URL?

    let bikesAvailable: Int
    let docksAvailable: Int
    let isInstalled: Bool
    let isRenting: Bool
    let isReturning: Bool
    let lastReportedDate: Date?

    var canRent: Bool {
        isInstalled && isRenting && bikesAvailable >= 1
    }

    var canReturn: Bool {
        isInstalled && isReturning && docksAvailable >= 1
    }

    /// 残り1台は移動中の在庫切れリスクが高いため警告ステータスとする
    var rentStockHealth: StockHealth {
        guard canRent else { return .unavailable }
        return bikesAvailable == 1 ? .criticalLow : .sufficient
    }

    /// 空きラック残り1枠は到着時の満車リスクが高いため警告ステータスとする
    var returnStockHealth: StockHealth {
        guard canReturn else { return .unavailable }
        return docksAvailable == 1 ? .criticalLow : .sufficient
    }

    static func == (lhs: Station, rhs: Station) -> Bool {
        lhs.id == rhs.id &&
        lhs.coordinate.latitude == rhs.coordinate.latitude &&
        lhs.coordinate.longitude == rhs.coordinate.longitude &&
        lhs.bikesAvailable == rhs.bikesAvailable &&
        lhs.docksAvailable == rhs.docksAvailable &&
        lhs.isInstalled == rhs.isInstalled &&
        lhs.isRenting == rhs.isRenting &&
        lhs.isReturning == rhs.isReturning
    }
}
