import Foundation

struct HTTPError: LocalizedError {
    var status: Int
    var message: String

    var errorDescription: String? {
        switch status {
        case 401, 403: "Access denied (\(status)). Check the API key; it may have expired."
        default: message.isEmpty ? "Server error \(status)" : "\(message) (\(status))"
        }
    }
}

struct AppError: LocalizedError {
    var errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

enum HTTP {
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        return URLSession(configuration: config)
    }()

    static func send(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AppError("Invalid server response") }
        guard (200..<300).contains(http.statusCode) else {
            throw HTTPError(status: http.statusCode, message: errorMessage(in: data))
        }
        return data
    }

    /// Understands `{"error": "..."}` (Homebox) and `{"error": {"message": "..."}}` (Anthropic).
    private static func errorMessage(in data: Data) -> String {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return "" }
        if let text = json["error"] as? String { return text }
        return (json["error"] as? [String: Any])?["message"] as? String ?? ""
    }
}

extension Error {
    /// True when the server could not be reached (directly or behind a proxy), so the work should simply wait.
    var isConnectivity: Bool {
        if let http = self as? HTTPError { return (502...504).contains(http.status) }
        return self is URLError
    }

    var isAccessDenied: Bool { [401, 403].contains((self as? HTTPError)?.status) }

    var isCancelled: Bool {
        self is CancellationError || (self as? URLError)?.code == .cancelled
    }
}
