import Foundation

/// `{server}/api/dex/…` with the Nucleus ID bearer token. The only code that talks to the Dex server.
@MainActor
struct DexAPI {
    let auth: NucleusID

    enum Failure: Error, Equatable {
        case http(Int, String?)

        var message: String {
            switch self {
            case .http(let code, let reason): reason ?? "HTTP \(code)"
            }
        }
    }

    static let base = "api/dex"

    /// `missingOK`: a 404 gives nil instead of throwing (the record is already gone).
    func call(_ method: String, _ path: String, query: [String: String] = [:], body: JSONValue? = nil, missingOK: Bool = false) async throws -> Data? {
        var url = NucleusID.origin.appending(path: Self.base).appending(path: path)
        if !query.isEmpty {
            url.append(queryItems: query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) })
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 30
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONEncoder().encode(body)
        }
        let (data, response) = try await auth.authorized(req)
        if response.statusCode == 404, missingOK { return nil }
        guard (200..<300).contains(response.statusCode) else { throw Self.failure(response.statusCode, data) }
        return data
    }

    func get<T: Decodable>(_ type: T.Type, _ path: String, query: [String: String] = [:]) async throws -> T {
        let data = try await call("GET", path, query: query) ?? Data()
        return try JSONDecoder().decode(T.self, from: data)
    }

    func json(_ method: String, _ path: String, body: JSONValue? = nil, missingOK: Bool = false) async throws -> JSONValue? {
        guard let data = try await call(method, path, body: body, missingOK: missingOK) else { return nil }
        return data.isEmpty ? .null : try JSONDecoder().decode(JSONValue.self, from: data)
    }

    private static func failure(_ code: Int, _ data: Data) -> Failure {
        let body = (try? JSONDecoder().decode(JSONValue.self, from: data))?.object
        let message = body?["error"]?.string ?? body?["error"]?.object?["message"]?.string ?? body?["message"]?.string
        return .http(code, message)
    }
}

extension Error {
    /// A short line for a toast or a footer.
    var dexMessage: String {
        if let f = self as? DexAPI.Failure {
            if case .http(403, _) = f { return String(localized: "This account can't use Dex on the server.") }
            return f.message
        }
        if self is URLError { return String(localized: "Couldn't reach the server.") }
        if (self as? NucleusID.Failure) == .signedOut { return String(localized: "Sign in to your Nucleus server first.") }
        return localizedDescription
    }
}
