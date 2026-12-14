import Foundation

@MainActor
final class SpotifyAPI {
    enum APIError: LocalizedError {
        case http(Int, String)

        var errorDescription: String? {
            switch self {
            case .http(403, let body) where body.contains("PREMIUM"):
                "Spotify says this account needs Premium to play. If you just turned Premium on, disconnect and connect Spotify again (⋯ menu)."
            case .http(404, let body) where body.contains("NO_ACTIVE_DEVICE") || body.contains("Device not found"):
                "No Spotify device is available. Open Spotify on your phone or computer, press play once, then try again."
            case .http(let code, let body):
                "Spotify API error \(code): \(body.prefix(200))"
            }
        }
    }

    private let auth: SpotifyAuth

    init(auth: SpotifyAuth) {
        self.auth = auth
    }

    static func endpoint(_ path: String, query: [String: String] = [:]) -> URL {
        var components = URLComponents(url: AppConfig.apiBaseURL.appending(path: path),
                                       resolvingAgainstBaseURL: false)!
        if !query.isEmpty {
            components.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        return components.url!
    }

    func get<T: Decodable>(_ url: URL) async throws -> T {
        try JSONDecoder().decode(T.self, from: try await rawRequest("GET", url))
    }

    /// GET that may return 204/empty (e.g. /me/player when nothing is active).
    func getOptional<T: Decodable>(_ url: URL) async throws -> T? {
        let data = try await rawRequest("GET", url)
        guard !data.isEmpty else { return nil }
        return try JSONDecoder().decode(T.self, from: data)
    }

    func send(_ method: String, _ url: URL, body: [String: Any]? = nil) async throws {
        _ = try await rawRequest(method, url, body: body)
    }

    /// Fetches every page of a paginated endpoint by following `next` links.
    func allPages<Item: Decodable>(from firstURL: URL, maxItems: Int = .max) async throws -> [Item] {
        var items: [Item] = []
        var next: URL? = firstURL
        while let url = next, items.count < maxItems {
            let page: Paging<Item> = try await get(url)
            items.append(contentsOf: page.items)
            next = page.next.flatMap(URL.init(string:))
        }
        return Array(items.prefix(maxItems))
    }

    private func rawRequest(_ method: String, _ url: URL,
                            body: [String: Any]? = nil, isRetry: Bool = false) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(try await auth.validAccessToken())", forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }

        let (data, response) = try await URLSession.shared.data(for: request)
        let http = response as? HTTPURLResponse
        let status = http?.statusCode ?? 0
        if !(200...299).contains(status) {
            NSLog("%@", "SPOTIFY \(method) \(url.path) → \(status)"
                  + (http?.value(forHTTPHeaderField: "Retry-After").map { " Retry-After=\($0)s" } ?? ""))
        }
        switch status {
        case 200...299:
            return data
        case 401 where !isRetry:
            return try await rawRequest(method, url, body: body, isRetry: true)
        case 429 where !isRetry:
            let retryAfter = http?.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) ?? 1
            // A long ban: give up now rather than hang; callers fall back to saved data.
            guard retryAfter <= 30 else { throw APIError.http(429, "Rate limited for \(Int(retryAfter))s") }
            try await Task.sleep(nanoseconds: UInt64((retryAfter + 0.5) * 1_000_000_000))
            return try await rawRequest(method, url, body: body, isRetry: true)
        default:
            #if DEBUG
            print("Spotify \(method) \(url.path) → \(http?.statusCode ?? 0): \(String(data: data, encoding: .utf8) ?? "")")
            #endif
            throw APIError.http(http?.statusCode ?? 0, String(data: data, encoding: .utf8) ?? "")
        }
    }
}
