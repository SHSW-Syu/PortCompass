import Foundation

struct GBFSEnvelope<T: Decodable & Sendable>: Decodable, Sendable {
    let lastUpdated: Int
    let ttl: Int
    let version: String?
    let data: T

    enum CodingKeys: String, CodingKey {
        case lastUpdated = "last_updated"
        case ttl
        case version
        case data
    }
}

struct GBFSStationInformationPayload: Decodable, Sendable {
    let stations: [GBFSStationInfoDTO]
}

struct GBFSStationInfoDTO: Decodable, Sendable {
    let stationId: String
    let name: String
    let lat: Double
    let lon: Double
    let address: String?
    let capacity: Int?
    let regionId: String?
    let rentalUris: GBFSRentalURIsDTO?

    enum CodingKeys: String, CodingKey {
        case stationId = "station_id"
        case name, lat, lon, address, capacity
        case regionId = "region_id"
        case rentalUris = "rental_uris"
    }
}

struct GBFSRentalURIsDTO: Decodable, Sendable {
    let ios: String?
    let android: String?
    let web: String?
}

struct GBFSStationStatusPayload: Decodable, Sendable {
    let stations: [GBFSStationStatusDTO]
}

struct GBFSStationStatusDTO: Decodable, Sendable {
    let stationId: String
    let numBikesAvailable: Int
    let numDocksAvailable: Int
    let isInstalled: Bool
    let isRenting: Bool
    let isReturning: Bool
    let lastReported: Int?

    enum CodingKeys: String, CodingKey {
        case stationId = "station_id"
        case numBikesAvailable = "num_bikes_available"
        case numDocksAvailable = "num_docks_available"
        case isInstalled = "is_installed"
        case isRenting = "is_renting"
        case isReturning = "is_returning"
        case lastReported = "last_reported"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.stationId = try container.decode(String.self, forKey: .stationId)
        self.numBikesAvailable = try container.decodeIfPresent(Int.self, forKey: .numBikesAvailable) ?? 0
        self.numDocksAvailable = try container.decodeIfPresent(Int.self, forKey: .numDocksAvailable) ?? 0
        self.isInstalled = Self.decodeFlexibleBool(from: container, forKey: .isInstalled, default: true)
        self.isRenting = Self.decodeFlexibleBool(from: container, forKey: .isRenting, default: true)
        self.isReturning = Self.decodeFlexibleBool(from: container, forKey: .isReturning, default: true)
        self.lastReported = try container.decodeIfPresent(Int.self, forKey: .lastReported)
    }

    /// GBFS v2系のBool表現と旧バージョンの0/1整数表現の双方に対応
    private static func decodeFlexibleBool(
        from container: KeyedDecodingContainer<CodingKeys>,
        forKey key: CodingKeys,
        default defaultValue: Bool
    ) -> Bool {
        if let boolValue = try? container.decode(Bool.self, forKey: key) {
            return boolValue
        }
        if let intValue = try? container.decode(Int.self, forKey: key) {
            return intValue != 0
        }
        return defaultValue
    }
}
