import CoreLocation
import Foundation

struct IsochroneFeatureCollectionDTO: Decodable, Sendable {
    let features: [IsochroneFeatureDTO]
}

struct IsochroneFeatureDTO: Decodable, Sendable {
    let geometry: IsochroneGeometryDTO
}

struct IsochroneGeometryDTO: Decodable, Sendable {
    let type: String
    /// GeoJSONのPolygon座標配列（[経度, 緯度]の順）
    let coordinates: [[[Double]]]

    var outerRingCoordinates: [CLLocationCoordinate2D] {
        guard let outerRing = coordinates.first else { return [] }
        return outerRing.compactMap { pair in
            guard pair.count >= 2 else { return nil }
            return CLLocationCoordinate2D(latitude: pair[1], longitude: pair[0])
        }
    }
}
