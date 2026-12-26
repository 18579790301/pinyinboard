import Foundation

/// 扫码得到的地址：http://192.168.1.8:8765/pair?k=ABC123
struct SyncEndpoint {
    let base: URL
    let token: String

    init?(raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let comps = URLComponents(string: trimmed),
              let scheme = comps.scheme, scheme.hasPrefix("http"),
              let host = comps.host else { return nil }
        var port = comps.port ?? 8765
        if port <= 0 { port = 8765 }
        guard let baseURL = URL(string: "\(scheme)://\(host):\(port)") else { return nil }
        let token = comps.queryItems?.first(where: { $0.name == "k" })?.value ?? ""
        guard !token.isEmpty else { return nil }
        self.base = baseURL
        self.token = token
    }
}

enum SyncError: LocalizedError {
    case badResponse
    case server(String)

    var errorDescription: String? {
        switch self {
        case .badResponse: return "服务器返回异常"
        case .server(let msg): return msg
        }
    }
}

enum SyncClient {

    static func sync(endpoint: SyncEndpoint,
                     payload: SyncPayload,
                     completion: @escaping (Result<SyncPayload, Error>) -> Void) {
        post(endpoint: endpoint, path: "/api/sync", payload: payload, completion: completion)
    }

    static func pull(endpoint: SyncEndpoint,
                     completion: @escaping (Result<SyncPayload, Error>) -> Void) {
        post(endpoint: endpoint, path: "/api/pull", payload: SyncPayload(version: 1, uni: [:], bi: [:], snippets: []),
             completion: completion)
    }

    private static func post(endpoint: SyncEndpoint,
                             path: String,
                             payload: SyncPayload,
                             completion: @escaping (Result<SyncPayload, Error>) -> Void) {
        guard let url = URL(string: path + "?k=" + endpoint.token, relativeTo: endpoint.base) else {
            completion(.failure(SyncError.badResponse))
            return
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 8
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        do {
            request.httpBody = try JSONEncoder().encode(payload)
        } catch {
            completion(.failure(error))
            return
        }

        URLSession.shared.dataTask(with: request) { data, response, error in
            DispatchQueue.main.async {
                if let error = error {
                    completion(.failure(error))
                    return
                }
                guard let data = data,
                      let http = response as? HTTPURLResponse else {
                    completion(.failure(SyncError.badResponse))
                    return
                }
                if http.statusCode != 200 {
                    let msg = String(data: data, encoding: .utf8) ?? "HTTP \(http.statusCode)"
                    completion(.failure(SyncError.server(msg)))
                    return
                }
                do {
                    let merged = try JSONDecoder().decode(SyncPayload.self, from: data)
                    completion(.success(merged))
                } catch {
                    completion(.failure(error))
                }
            }
        }.resume()
    }
}
