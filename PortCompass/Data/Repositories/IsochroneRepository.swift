import CoreLocation
import Foundation
import MapKit

protocol IsochroneRepositoryProtocol: Sendable {
    func fetchIsochrone(
        center: CLLocationCoordinate2D,
        rangeSeconds: Int
    ) async -> IsochronePolygon
}

protocol ExplorePOISearching: Sendable {
    func searchPOIs(
        category: ExploreCategory,
        in boundingBox: GeoBoundingBox
    ) async -> [POICandidate]
}

struct IsochroneRepository: IsochroneRepositoryProtocol {
    private let apiKey: String
    private let session: URLSession

    private static let sampleCenter = CLLocationCoordinate2D(latitude: 35.7314, longitude: 139.7287)

    init(
        apiKey: String = AppConfiguration.openRouteServiceAPIKey,
        session: URLSession = .shared
    ) {
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.session = session
    }

    func fetchIsochrone(
        center: CLLocationCoordinate2D,
        rangeSeconds: Int = 1320
    ) async -> IsochronePolygon {
        if !apiKey.isEmpty,
           let livePolygon = try? await requestOpenRouteService(center: center, rangeSeconds: rangeSeconds) {
            return livePolygon
        }
        return loadFallbackPolygon(centeredAt: center, rangeSeconds: rangeSeconds)
    }

    private func requestOpenRouteService(
        center: CLLocationCoordinate2D,
        rangeSeconds: Int
    ) async throws -> IsochronePolygon? {
        let url = URL(string: "https://api.openrouteservice.org/v2/isochrones/cycling-electric")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 8
        request.setValue(apiKey, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let payload: [String: Any] = [
            "locations": [[center.longitude, center.latitude]],
            "range": [rangeSeconds]
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            return nil
        }

        let dto = try JSONDecoder().decode(IsochroneFeatureCollectionDTO.self, from: data)
        guard let ring = dto.features.first?.geometry.outerRingCoordinates,
              let bbox = GeoPolygonFilter.boundingBox(for: ring) else {
            return nil
        }

        return IsochronePolygon(
            ring: ring,
            boundingBox: bbox,
            durationSeconds: rangeSeconds,
            isFallbackSample: false
        )
    }

    private func loadFallbackPolygon(
        centeredAt target: CLLocationCoordinate2D,
        rangeSeconds: Int
    ) -> IsochronePolygon {
        let baseRing = loadBundledSampleRing() ?? Self.defaultSampleRing
        let latOffset = target.latitude - Self.sampleCenter.latitude
        let lonOffset = target.longitude - Self.sampleCenter.longitude
        let scale = Double(rangeSeconds) / 1320.0

        let shiftedRing = baseRing.map { coord in
            let dLat = (coord.latitude - Self.sampleCenter.latitude) * scale
            let dLon = (coord.longitude - Self.sampleCenter.longitude) * scale
            return CLLocationCoordinate2D(
                latitude: Self.sampleCenter.latitude + latOffset + dLat,
                longitude: Self.sampleCenter.longitude + lonOffset + dLon
            )
        }

        let bbox = GeoPolygonFilter.boundingBox(for: shiftedRing) ?? GeoBoundingBox(
            minLat: target.latitude - 0.02,
            maxLat: target.latitude + 0.02,
            minLon: target.longitude - 0.025,
            maxLon: target.longitude + 0.025
        )

        return IsochronePolygon(
            ring: shiftedRing,
            boundingBox: bbox,
            durationSeconds: rangeSeconds,
            isFallbackSample: true
        )
    }

    private func loadBundledSampleRing() -> [CLLocationCoordinate2D]? {
        guard let url = Bundle.main.url(forResource: "otsuka_22min_isochrone", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let dto = try? JSONDecoder().decode(IsochroneFeatureCollectionDTO.self, from: data),
              let ring = dto.features.first?.geometry.outerRingCoordinates,
              ring.count >= 3 else {
            return nil
        }
        return ring
    }

    private static let defaultSampleRing: [CLLocationCoordinate2D] = [
        CLLocationCoordinate2D(latitude: 35.7582, longitude: 139.7287),
        CLLocationCoordinate2D(latitude: 35.7545, longitude: 139.7425),
        CLLocationCoordinate2D(latitude: 35.7440, longitude: 139.7548),
        CLLocationCoordinate2D(latitude: 35.7320, longitude: 139.7615),
        CLLocationCoordinate2D(latitude: 35.7185, longitude: 139.7580),
        CLLocationCoordinate2D(latitude: 35.7082, longitude: 139.7510),
        CLLocationCoordinate2D(latitude: 35.7042, longitude: 139.7392),
        CLLocationCoordinate2D(latitude: 35.7058, longitude: 139.7265),
        CLLocationCoordinate2D(latitude: 35.7105, longitude: 139.7142),
        CLLocationCoordinate2D(latitude: 35.7192, longitude: 139.7045),
        CLLocationCoordinate2D(latitude: 35.7302, longitude: 139.6995),
        CLLocationCoordinate2D(latitude: 35.7425, longitude: 139.7028),
        CLLocationCoordinate2D(latitude: 35.7520, longitude: 139.7135),
        CLLocationCoordinate2D(latitude: 35.7582, longitude: 139.7287)
    ]
}

// MARK: - 全国6広域シャード遅延ロード ＋ 自治体提携レイヤー統合ストア

nonisolated private struct ShardSpotRecordDTO: Decodable, Sendable {
    let name: String
    let shortLabel: String
    let category: String
    let lat: Double
    let lon: Double
    let qualification: String
    let sourceType: String
    let sourceLabel: String?
}

nonisolated private struct RegionalShardMeta: Sendable {
    let resourceName: String
    let minLat: Double
    let maxLat: Double
    let minLon: Double
    let maxLon: Double

    func intersects(minLat oMinLat: Double, maxLat oMaxLat: Double, minLon oMinLon: Double, maxLon oMaxLon: Double) -> Bool {
        !(oMaxLat < minLat || oMinLat > maxLat || oMaxLon < minLon || oMinLon > maxLon)
    }
}

private actor RegionalShardStore {
    static let shared = RegionalShardStore()

    private static let shards: [RegionalShardMeta] = [
        RegionalShardMeta(resourceName: "spots_kanto", minLat: 34.80, maxLat: 37.20, minLon: 138.30, maxLon: 141.00),
        RegionalShardMeta(resourceName: "spots_kansai", minLat: 33.40, maxLat: 35.85, minLon: 134.10, maxLon: 136.60),
        RegionalShardMeta(resourceName: "spots_chubu", minLat: 34.50, maxLat: 38.60, minLon: 135.90, maxLon: 139.20),
        RegionalShardMeta(resourceName: "spots_hokkaido_tohoku", minLat: 36.80, maxLat: 45.65, minLon: 139.00, maxLon: 145.90),
        RegionalShardMeta(resourceName: "spots_chugoku_shikoku", minLat: 32.70, maxLat: 35.70, minLon: 130.80, maxLon: 134.90),
        RegionalShardMeta(resourceName: "spots_kyushu_okinawa", minLat: 24.00, maxLat: 34.10, minLon: 122.90, maxLon: 132.10)
    ]

    private var cachedShardRecords: [String: [ShardSpotRecordDTO]] = [:]
    private var cachedPartnerRecords: [ShardSpotRecordDTO]?

    func records(
        categoryRawValue: String,
        minLat: Double,
        maxLat: Double,
        minLon: Double,
        maxLon: Double
    ) -> [ShardSpotRecordDTO] {
        // 1. 第2・第3層（自治体・提携追加枠）を優先ロード
        let partners = loadPartnerRecords().filter {
            $0.category == categoryRawValue &&
            $0.lat >= minLat && $0.lat <= maxLat &&
            $0.lon >= minLon && $0.lon <= maxLon
        }

        // 2. 等時圏の外接矩形と交差する広域シャード（第1層：全国客観基準）のみオンデマンド読込
        let matchingShards = Self.shards.filter {
            $0.intersects(minLat: minLat, maxLat: maxLat, minLon: minLon, maxLon: maxLon)
        }

        var baseRecords: [ShardSpotRecordDTO] = []
        for shard in matchingShards {
            let records = loadShard(named: shard.resourceName)
            for rec in records where rec.category == categoryRawValue {
                if rec.lat >= minLat && rec.lat <= maxLat && rec.lon >= minLon && rec.lon <= maxLon {
                    baseRecords.append(rec)
                }
            }
        }

        // 提携・自治体レイヤーと重複する同一地点（120m以内または同名）は自治体ラベル付きを優先マージ
        var merged = partners
        for rec in baseRecords {
            let isDuplicate = merged.contains { existing in
                existing.name == rec.name ||
                (abs(existing.lat - rec.lat) < 0.0011 && abs(existing.lon - rec.lon) < 0.0011)
            }
            if !isDuplicate {
                merged.append(rec)
            }
        }
        return merged
    }

    private func loadPartnerRecords() -> [ShardSpotRecordDTO] {
        if let cached = cachedPartnerRecords {
            return cached
        }
        let decoded = decodeBundleJSON(named: "spots_partner_curated")
        cachedPartnerRecords = decoded
        return decoded
    }

    private func loadShard(named resourceName: String) -> [ShardSpotRecordDTO] {
        if let cached = cachedShardRecords[resourceName] {
            return cached
        }
        let decoded = decodeBundleJSON(named: resourceName)
        cachedShardRecords[resourceName] = decoded
        return decoded
    }

    private func decodeBundleJSON(named name: String) -> [ShardSpotRecordDTO] {
        let url = Bundle.main.url(forResource: name, withExtension: "json")
            ?? Bundle.main.url(forResource: name, withExtension: "json", subdirectory: "SpotCatalog")
        guard let validURL = url,
              let data = try? Data(contentsOf: validURL),
              let decoded = try? JSONDecoder().decode([ShardSpotRecordDTO].self, from: data) else {
            return []
        }
        return decoded
    }
}

struct CompositeExploreSpotService: ExplorePOISearching {
    private let shardStore = RegionalShardStore.shared

    func searchPOIs(
        category: ExploreCategory,
        in boundingBox: GeoBoundingBox
    ) async -> [POICandidate] {
        let dtoList = await shardStore.records(
            categoryRawValue: category.rawValue,
            minLat: boundingBox.minLat,
            maxLat: boundingBox.maxLat,
            minLon: boundingBox.minLon,
            maxLon: boundingBox.maxLon
        )

        let shardCandidates = dtoList.map { Self.toCandidate($0, category: category) }

        // シャードJSONが生成済みのエリアでは第1層客観カタログ＋第2層自治体データのみで完結
        if !shardCandidates.isEmpty {
            return Self.capDensityIfNeeded(shardCandidates, maxCountPerCategory: 8)
        }

        // スクリプト未実行環境向けのセーフティネット（内蔵ベースライン＋ノイズ除外MapKit補完）
        let builtIn = Self.builtInFallbackRecords.filter {
            $0.category == category && boundingBox.contains($0.coordinate)
        }
        if builtIn.count >= 3 {
            return builtIn
        }
        let dynamic = await fetchFilteredDynamicPOIs(
            category: category,
            in: boundingBox,
            existing: builtIn
        )
        return builtIn + dynamic
    }

    /// 同一22分圏内で特定カテゴリが過密にならないよう、空間分散を保ちつつ上位候補へ整える
    private static func capDensityIfNeeded(
        _ candidates: [POICandidate],
        maxCountPerCategory: Int
    ) -> [POICandidate] {
        guard candidates.count > maxCountPerCategory else { return candidates }
        var selected: [POICandidate] = []
        var selectedLocs: [CLLocation] = []

        for item in candidates {
            let loc = CLLocation(latitude: item.coordinate.latitude, longitude: item.coordinate.longitude)
            if selectedLocs.contains(where: { $0.distance(from: loc) < 420 }) {
                continue
            }
            selected.append(item)
            selectedLocs.append(loc)
            if selected.count >= maxCountPerCategory { break }
        }
        return selected
    }

    private static func toCandidate(_ dto: ShardSpotRecordDTO, category: ExploreCategory) -> POICandidate {
        let spotSource: SpotSource
        switch dto.sourceType {
        case "municipality":
            spotSource = .municipalityCurated(label: dto.sourceLabel ?? "自治体周遊選定")
        case "partner":
            spotSource = .partnerCampaign(label: dto.sourceLabel ?? "地域提携")
        default:
            spotSource = .publicStandard
        }

        return POICandidate(
            name: dto.name,
            category: category,
            coordinate: CLLocationCoordinate2D(latitude: dto.lat, longitude: dto.lon),
            subtitle: nil,
            shortMapLabel: dto.shortLabel,
            qualificationTag: dto.qualification,
            source: spotSource
        )
    }

    private func fetchFilteredDynamicPOIs(
        category: ExploreCategory,
        in boundingBox: GeoBoundingBox,
        existing: [POICandidate]
    ) async -> [POICandidate] {
        let region = MKCoordinateRegion(
            center: boundingBox.center,
            latitudinalMeters: boundingBox.latSpanMeters,
            longitudinalMeters: boundingBox.lonSpanMeters
        )

        let rawItems = await withTaskGroup(of: [MKMapItem].self) { group in
            for keyword in category.fallbackKeywords {
                group.addTask {
                    let request = MKLocalSearch.Request()
                    request.naturalLanguageQuery = keyword
                    request.resultTypes = .pointOfInterest
                    request.region = region
                    let response = try? await MKLocalSearch(request: request).start()
                    return response?.mapItems ?? []
                }
            }
            var items: [MKMapItem] = []
            for await batch in group {
                items.append(contentsOf: batch)
            }
            return items
        }

        var acceptedLocations = existing.map {
            CLLocation(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude)
        }
        var filtered: [POICandidate] = []

        for item in rawItems {
            guard let name = item.name?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty,
                  Self.passesObjectiveHygiene(name: name) else {
                continue
            }

            let coord = item.placemark.coordinate
            let loc = CLLocation(latitude: coord.latitude, longitude: coord.longitude)
            guard !acceptedLocations.contains(where: { $0.distance(from: loc) < 450 }) else { continue }

            acceptedLocations.append(loc)
            filtered.append(
                POICandidate(
                    name: name,
                    category: category,
                    coordinate: coord,
                    subtitle: item.placemark.title,
                    qualificationTag: "公共・地域拠点",
                    source: .publicStandard
                )
            )
            if filtered.count >= 6 { break }
        }
        return filtered
    }

    private static func passesObjectiveHygiene(name: String) -> Bool {
        let noiseTokens = [
            "児童遊園", "小公園", "緑地", "遊び場", "駐車場", "駐輪場",
            "コンビニ", "セブン", "ローソン", "ファミリーマート",
            "スターバックス", "ドトール", "タリーズ", "マクドナルド",
            "パチンコ", "カラオケ", "ドラッグ"
        ]
        return !noiseTokens.contains { name.contains($0) }
    }

    private static let builtInFallbackRecords: [POICandidate] = [
        POICandidate(name: "六義園", category: .park, coordinate: .init(latitude: 35.7329, longitude: 139.7464), shortMapLabel: "六義園", qualificationTag: "特別名勝・都立文化財庭園（約8.8ha）"),
        POICandidate(name: "飛鳥山公園", category: .park, coordinate: .init(latitude: 35.7510, longitude: 139.7380), shortMapLabel: "飛鳥山公園", qualificationTag: "歴史公園・博物館群（約7.3ha）"),
        POICandidate(name: "旧古河庭園", category: .park, coordinate: .init(latitude: 35.7429, longitude: 139.7461), shortMapLabel: "旧古河庭園", qualificationTag: "国指定名勝・都立文化財庭園"),
        POICandidate(name: "巣鴨地蔵通り商店街", category: .shopping, coordinate: .init(latitude: 35.7366, longitude: 139.7336), shortMapLabel: "巣鴨地蔵通り", qualificationTag: "振興組合登録商店街"),
        POICandidate(name: "サンシャインシティ（水族館・展望公園）", category: .leisure, coordinate: .init(latitude: 35.7289, longitude: 139.7196), shortMapLabel: "サンシャイン", qualificationTag: "博物館相当施設・広域複合街区"),
        POICandidate(name: "東洋文庫ミュージアム", category: .sightseeing, coordinate: .init(latitude: 35.7317, longitude: 139.7483), shortMapLabel: "東洋文庫", qualificationTag: "登録博物館・東洋学専門図書館")
    ]
}
