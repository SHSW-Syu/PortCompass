import CoreLocation
import Foundation

/// スポット選出のデータソース階層（客観基準ベース層と自治体・提携追加層を明確に分離）
enum SpotSource: Sendable, Equatable {
    /// 第1層：面積・法定区分・登録商店街等の全国統一客観基準（非商業）
    case publicStandard
    /// 第2層：自治体オープンデータ・観光課推薦リスト
    case municipalityCurated(label: String)
    /// 第3層：地域パートナー提携・キャンペーン枠
    case partnerCampaign(label: String)

    var disclosureBadgeText: String? {
        switch self {
        case .publicStandard:
            return nil
        case .municipalityCurated(let label):
            return label
        case .partnerCampaign(let label):
            return "提携: \(label)"
        }
    }
}

/// 週末・日常の回遊関心度順に整理した4分類（すべて正面2D塗りつぶしシルエットアイコンで統一）
enum ExploreCategory: String, CaseIterable, Identifiable, Codable, Sendable {
    case park
    case shopping
    case leisure
    case sightseeing

    var id: String { rawValue }

    var title: String {
        switch self {
        case .park: return "公園・庭園"
        case .shopping: return "商店街・街区"
        case .leisure: return "レジャー・劇場"
        case .sightseeing: return "文化・名所"
        }
    }

    var usesFilledToriiSilhouette: Bool {
        self == .sightseeing
    }

    var iconName: String {
        switch self {
        case .park: return "tree.fill"
        case .shopping: return "bag.fill"
        case .leisure: return "sparkles"
        case .sightseeing: return "mappin"
        }
    }

    /// ベースカタログ範囲外エリアでの動的補完検索キーワード
    var fallbackKeywords: [String] {
        switch self {
        case .park: return ["庭園", "総合公園"]
        case .shopping: return ["商店街"]
        case .leisure: return ["水族館", "劇場", "温泉"]
        case .sightseeing: return ["博物館", "美術館", "神社"]
        }
    }
}

struct GeoBoundingBox: Sendable, Equatable {
    let minLat: Double
    let maxLat: Double
    let minLon: Double
    let maxLon: Double

    var center: CLLocationCoordinate2D {
        CLLocationCoordinate2D(
            latitude: (minLat + maxLat) / 2.0,
            longitude: (minLon + maxLon) / 2.0
        )
    }

    var latSpanMeters: CLLocationDistance {
        max(1000, (maxLat - minLat) * 111_000.0)
    }

    var lonSpanMeters: CLLocationDistance {
        let cosLat = max(0.1, cos(center.latitude * .pi / 180.0))
        return max(1000, (maxLon - minLon) * 111_000.0 * cosLat)
    }

    func contains(_ coordinate: CLLocationCoordinate2D) -> Bool {
        coordinate.latitude >= minLat &&
        coordinate.latitude <= maxLat &&
        coordinate.longitude >= minLon &&
        coordinate.longitude <= maxLon
    }

    func padded(byMeters meters: CLLocationDistance) -> GeoBoundingBox {
        let latDelta = meters / 111_000.0
        let lonDelta = meters / (111_000.0 * max(0.1, cos(center.latitude * .pi / 180.0)))
        return GeoBoundingBox(
            minLat: minLat - latDelta,
            maxLat: maxLat + latDelta,
            minLon: minLon - lonDelta,
            maxLon: maxLon + lonDelta
        )
    }
}

struct IsochronePolygon: Sendable, Equatable {
    let ring: [CLLocationCoordinate2D]
    let boundingBox: GeoBoundingBox
    let durationSeconds: Int
    let isFallbackSample: Bool

    static func == (lhs: IsochronePolygon, rhs: IsochronePolygon) -> Bool {
        guard lhs.ring.count == rhs.ring.count,
              lhs.boundingBox == rhs.boundingBox,
              lhs.durationSeconds == rhs.durationSeconds,
              lhs.isFallbackSample == rhs.isFallbackSample else {
            return false
        }
        return zip(lhs.ring, rhs.ring).allSatisfy {
            $0.latitude == $1.latitude && $0.longitude == $1.longitude
        }
    }
}

struct POICandidate: Sendable {
    let name: String
    let shortMapLabel: String
    let category: ExploreCategory
    let coordinate: CLLocationCoordinate2D
    let subtitle: String?
    let qualificationTag: String?
    let source: SpotSource

    init(
        name: String,
        category: ExploreCategory,
        coordinate: CLLocationCoordinate2D,
        subtitle: String? = nil,
        shortMapLabel: String? = nil,
        qualificationTag: String? = nil,
        source: SpotSource = .publicStandard
    ) {
        self.name = name
        self.shortMapLabel = shortMapLabel ?? Self.makeShortLabel(from: name)
        self.category = category
        self.coordinate = coordinate
        self.subtitle = subtitle
        self.qualificationTag = qualificationTag
        self.source = source
    }

    private static func makeShortLabel(from raw: String) -> String {
        let base = raw.split(separator: "（").first.map(String.init) ?? raw
        if base.count <= 8 { return base }
        return String(base.prefix(7)) + "…"
    }
}

struct ExploreSpot: Identifiable, Sendable, Equatable {
    let id: String
    let name: String
    let shortMapLabel: String
    let category: ExploreCategory
    let coordinate: CLLocationCoordinate2D
    let subtitle: String?
    let qualificationTag: String?
    let source: SpotSource
    let nearestReturnStation: Station
    let walkToStationMeters: CLLocationDistance
    let estimatedRideMinutes: Int

    var walkMinutes: Int {
        max(1, Int(ceil(walkToStationMeters / 80.0)))
    }

    static func == (lhs: ExploreSpot, rhs: ExploreSpot) -> Bool {
        lhs.id == rhs.id &&
        lhs.nearestReturnStation == rhs.nearestReturnStation &&
        Int(lhs.walkToStationMeters) == Int(rhs.walkToStationMeters) &&
        lhs.estimatedRideMinutes == rhs.estimatedRideMinutes
    }
}
