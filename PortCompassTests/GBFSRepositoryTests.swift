import CoreLocation
import Foundation
import Testing
@testable import PortCompass

@Suite("GBFSRepositoryキャッシュ・マージ検証")
struct GBFSRepositoryTests {
    @Test("静的情報と在庫情報を並列取得してマージし、TTL内はキャッシュを返す")
    func mergesDataAndRespectsTTL() async throws {
        let infoURL = URL(string: "https://example.com/station_information.json")!
        let statusURL = URL(string: "https://example.com/station_status.json")!

        let infoJSON = """
        {
          "last_updated": 1700000000,
          "ttl": 60,
          "version": "2.3",
          "data": {
            "stations": [
              {
                "station_id": "st_1",
                "name": "大塚駅前ポート",
                "lat": 35.7314,
                "lon": 139.7287,
                "capacity": 10,
                "rental_uris": { "ios": "hellocycling://port/st_1" }
              },
              {
                "station_id": "st_orphan",
                "name": "在庫情報欠損ポート",
                "lat": 35.7300,
                "lon": 139.7200
              }
            ]
          }
        }
        """.data(using: .utf8)!

        let statusJSON = """
        {
          "last_updated": 1700000000,
          "ttl": 60,
          "version": "2.3",
          "data": {
            "stations": [
              {
                "station_id": "st_1",
                "num_bikes_available": 1,
                "num_docks_available": 9,
                "is_installed": 1,
                "is_renting": true,
                "is_returning": 1
              }
            ]
          }
        }
        """.data(using: .utf8)!

        let mockClient = MockHTTPClient(responses: [
            infoURL: infoJSON,
            statusURL: statusJSON
        ])

        let clock = MutableClock(now: Date(timeIntervalSince1970: 1_700_000_000))
        let repository = GBFSRepository(
            httpClient: mockClient,
            infoURL: infoURL,
            statusURL: statusURL,
            nowProvider: { clock.now }
        )

        let firstFetch = try await repository.fetchStations()
        #expect(firstFetch.count == 1)
        #expect(firstFetch.first?.id == "st_1")
        #expect(firstFetch.first?.rentStockHealth == .criticalLow)
        #expect(firstFetch.first?.iosDeepLink?.absoluteString == "hellocycling://port/st_1")
        #expect(await mockClient.requestCount(for: infoURL) == 1)
        #expect(await mockClient.requestCount(for: statusURL) == 1)

        // TTL内は再通信しない
        clock.advance(by: 30)
        _ = try await repository.fetchStations()
        #expect(await mockClient.requestCount(for: infoURL) == 1)
        #expect(await mockClient.requestCount(for: statusURL) == 1)

        // TTL超過後はstatusのみ再取得する
        clock.advance(by: 40)
        _ = try await repository.fetchStations()
        #expect(await mockClient.requestCount(for: infoURL) == 1)
        #expect(await mockClient.requestCount(for: statusURL) == 2)
    }
}

private actor MockHTTPClient: HTTPDataFetching {
    private let responses: [URL: Data]
    private var counts: [URL: Int] = [:]

    init(responses: [URL: Data]) {
        self.responses = responses
    }

    func data(from url: URL) async throws -> Data {
        counts[url, default: 0] += 1
        guard let data = responses[url] else {
            throw NetworkError.invalidHTTPResponse(statusCode: 404)
        }
        return data
    }

    func requestCount(for url: URL) -> Int {
        counts[url, default: 0]
    }
}

private final class MutableClock: @unchecked Sendable {
    var now: Date
    init(now: Date) { self.now = now }
    func advance(by seconds: TimeInterval) { now = now.addingTimeInterval(seconds) }
}
