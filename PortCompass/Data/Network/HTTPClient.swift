import Foundation

protocol HTTPDataFetching: Sendable {
    func data(from url: URL) async throws -> Data
}

enum NetworkError: Error, LocalizedError {
    case invalidHTTPResponse(statusCode: Int?)
    case decodingFailed(Error)

    var errorDescription: String? {
        switch self {
        case .invalidHTTPResponse:
            return "サーバーからの応答取得に失敗しました。通信環境をご確認ください。"
        case .decodingFailed:
            return "データの解析に失敗しました。"
        }
    }
}

struct URLSessionHTTPClient: HTTPDataFetching {
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func data(from url: URL) async throws -> Data {
        let (data, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse else {
            throw NetworkError.invalidHTTPResponse(statusCode: nil)
        }
        guard (200...299).contains(http.statusCode) else {
            throw NetworkError.invalidHTTPResponse(statusCode: http.statusCode)
        }
        return data
    }
}
