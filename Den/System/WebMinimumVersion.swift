import Foundation

/// 最低版本放在 Den 的網站上（`website/min-version.json`）：只有能改網站的人改得了，別人沒辦法先建一筆擋住大家。
struct WebMinimumVersion: MinimumVersionSource {
    private struct File: Decodable {
        let minimum: String
    }

    let session: URLSession

    func minimumVersion() async throws -> AppVersion {
        guard let url = URL(string: "https://den.noky.dev/min-version.json") else { throw URLError(.badURL) }
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        guard let version = AppVersion(try JSONDecoder().decode(File.self, from: data).minimum) else { throw URLError(.cannotParseResponse) }
        return version
    }
}
