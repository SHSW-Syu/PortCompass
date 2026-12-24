import CoreLocation
import Foundation

protocol GBFSRepositoryProtocol: Sendable {
    func fetchStations(forceRefreshStatus: Bool) async throws -> [Station]
    func fetchStations(
        near center: CLLocationCoordinate2D,
        radiusMeters: CLLocationDistance,
        forceRefreshStatus: Bool
    ) async throws -> [Station]
}

actor GBFSRepository: GBFSRepositoryProtocol {
    private let httpClient: HTTPDataFetching
    private let infoURL: URL
    private let statusURL: URL
    private let nowProvider: @Sendable () -> Date

    private var cachedInfos: [GBFSStationInfoDTO]?
    private var cachedStations: [Station] = []
    private var statusExpirationDate: Date = .distantPast

    init(
        httpClient: HTTPDataFetching = URLSessionHTTPClient(),
        infoURL: URL = URL(string: "https://api-public.odpt.org/api/v4/gbfs/hellocycling/station_information.json")!,
        statusURL: URL = URL(string: "https://api-public.odpt.org/api/v4/gbfs/hellocycling/station_status.json")!,
        nowProvider: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.httpClient = httpClient
        self.infoURL = infoURL
        self.statusURL = statusURL
        self.nowProvider = nowProvider
    }

    func fetchStations(forceRefreshStatus: Bool = false) async throws -> [Station] {
        let now = nowProvider()

        if !forceRefreshStatus, !cachedStations.isEmpty, now < statusExpirationDate {
            return cachedStations
        }

        // 初回のみ静的情報とリアルタイム在庫を並列取得し、以降は在庫情報のみ更新する
        if cachedInfos == nil {
            async let infoTask = fetchEnvelope(GBFSStationInformationPayload.self, from: infoURL)
            async let statusTask = fetchEnvelope(GBFSStationStatusPayload.self, from: statusURL)

            let (infoEnvelope, statusEnvelope) = try await (infoTask, statusTask)
            self.cachedInfos = infoEnvelope.data.stations
            updateCache(infos: infoEnvelope.data.stations, statusEnvelope: statusEnvelope, now: now)
            return cachedStations
        }

        let statusEnvelope = try await fetchEnvelope(GBFSStationStatusPayload.self, from: statusURL)
        updateCache(infos: cachedInfos ?? [], statusEnvelope: statusEnvelope, now: now)
        return cachedStations
    }

    func fetchStations(
        near center: CLLocationCoordinate2D,
        radiusMeters: CLLocationDistance,
        forceRefreshStatus: Bool = false
    ) async throws -> [Station] {
        let allStations = try await fetchStations(forceRefreshStatus: forceRefreshStatus)

        // 全件に対する距離計算を避けるため、緯度経度の外接矩形で一次フィルタリングを行う
        let latDelta = radiusMeters / 111_000.0
        let lonDelta = radiusMeters / (111_000.0 * max(0.1, cos(center.latitude * .pi / 180.0)))
        let centerLocation = CLLocation(latitude: center.latitude, longitude: center.longitude)

        return allStations.filter { station in
            guard abs(station.coordinate.latitude - center.latitude) <= latDelta,
                  abs(station.coordinate.longitude - center.longitude) <= lonDelta else {
                return false
            }
            let location = CLLocation(
                latitude: station.coordinate.latitude,
                longitude: station.coordinate.longitude
            )
            return centerLocation.distance(from: location) <= radiusMeters
        }
    }

    private func fetchEnvelope<T: Decodable & Sendable>(
        _ type: T.Type,
        from url: URL
    ) async throws -> GBFSEnvelope<T> {
        let data = try await httpClient.data(from: url)
        do {
            return try JSONDecoder().decode(GBFSEnvelope<T>.self, from: data)
        } catch {
            throw NetworkError.decodingFailed(error)
        }
    }

    private func updateCache(
        infos: [GBFSStationInfoDTO],
        statusEnvelope: GBFSEnvelope<GBFSStationStatusPayload>,
        now: Date
    ) {
        let statusById = Dictionary(
            statusEnvelope.data.stations.map { ($0.stationId, $0) },
            uniquingKeysWith: { _, latest in latest }
        )

        self.cachedStations = infos.compactMap { info in
            guard let status = statusById[info.stationId] else { return nil }
            return Station(
                id: info.stationId,
                name: info.name,
                coordinate: CLLocationCoordinate2D(latitude: info.lat, longitude: info.lon),
                address: info.address,
                capacity: info.capacity,
                iosDeepLink: info.rentalUris?.ios.flatMap(URL.init(string:)),
                bikesAvailable: status.numBikesAvailable,
                docksAvailable: status.numDocksAvailable,
                isInstalled: status.isInstalled,
                isRenting: status.isRenting,
                isReturning: status.isReturning,
                lastReportedDate: status.lastReported.map { Date(timeIntervalSince1970: TimeInterval($0)) }
            )
        }

        let effectiveTTL = TimeInterval(max(statusEnvelope.ttl, 30))
        self.statusExpirationDate = now.addingTimeInterval(effectiveTTL)
    }
}
