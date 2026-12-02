import Foundation

/// Builds GET requests against `https://api.tomtom.com` or a caller-supplied base URL.
enum TomTomEndpoint {
    static let requestTimeout: TimeInterval = 15

    static let defaultBase: URLComponents = {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.tomtom.com"
        return components
    }()

    static func base(_ url: URL?) -> URLComponents? {
        guard let url else { return defaultBase }
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: true),
              components.scheme?.isEmpty == false,
              components.host?.isEmpty == false else { return nil }
        components.query = nil
        components.fragment = nil
        return components
    }

    /// `encodedPath` must already be percent-encoded and start with "/"; query values are encoded here.
    static func request(base: URLComponents?, encodedPath: String, query: [(name: String, value: String)]) -> URLRequest? {
        guard var prefix = base?.string else { return nil }
        while prefix.hasSuffix("/") { prefix.removeLast() }
        let encodedQuery = query
            .map { "\($0.name)=\(URLText.encode($0.value, keeping: [":"]))" }
            .joined(separator: "&")
        guard let url = URL(string: prefix + encodedPath + "?" + encodedQuery) else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: requestTimeout)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }
}

/// Sends one request through the optional gate and turns transport and HTTP problems into `TomTomFailure`.
struct TomTomExchange: Sendable {
    let transport: any HTTPTransport
    let gate: TomTomRequestGate?

    /// `forbiddenAs` is what HTTP 403 means for the API being called: for Routing and Search it is a
    /// rejected key, for Traffic a key without that API enabled.
    func perform(_ request: URLRequest, key: TomTomAPIKey, forbiddenAs forbidden: TomTomFailure = .invalidAPIKey) async -> Result<Data, TomTomFailure> {
        if Task.isCancelled { return .failure(.cancelled) }
        if let gate {
            switch await gate.admit() {
            case .granted: break
            case .rateLimited: return .failure(.rateLimited)
            case .cancelled: return .failure(.cancelled)
            }
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch {
            return .failure(TomTomFailureMapping.failure(for: error))
        }
        let http = response as? HTTPURLResponse
        if http?.statusCode == 429, let gate { await gate.noteRateLimited() }
        if Task.isCancelled { return .failure(.cancelled) }
        guard let http else { return .failure(.unexpectedResponse) }
        if (200..<300).contains(http.statusCode) { return .success(data) }
        if http.statusCode == 403 { return .failure(forbidden) }
        return .failure(TomTomFailureMapping.failure(status: http.statusCode, body: data, key: key))
    }
}

enum TomTomFailureMapping {
    /// Routing engine codes from the Calculate Route "Structure of an error response" table.
    static let engineCodes = [
        "MAP_MATCHING_FAILURE", "NO_ROUTE_FOUND", "NO_RANGE_FOUND",
        "CANNOT_RESTORE_BASEROUTE", "BAD_INPUT", "COMPUTE_TIME_LIMIT_EXCEEDED"
    ]

    static func failure(for error: any Error) -> TomTomFailure {
        if error is CancellationError { return .cancelled }
        guard let urlError = error as? URLError else { return .unexpectedResponse }
        switch urlError.code {
        case .cancelled:
            return .cancelled
        case .timedOut:
            return .timedOut
        case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost,
             .dataNotAllowed, .dnsLookupFailed, .internationalRoamingOff:
            return .offline
        default:
            return .unexpectedResponse
        }
    }

    static func failure(status: Int, body: Data, key: TomTomAPIKey) -> TomTomFailure {
        switch status {
        case 401, 403: return .invalidAPIKey
        case 429: return .rateLimited
        default: break
        }
        let code = detailedCode(in: body, key: key)
        switch code {
        case "NO_ROUTE_FOUND": return .noRouteFound
        case "MAP_MATCHING_FAILURE": return .invalidLocation
        case "COMPUTE_TIME_LIMIT_EXCEEDED": return .timedOut
        default: break
        }
        switch status {
        case 408: return .timedOut
        // TomTom documents 596 ("Service not found") alongside 404 as a wrong path, not an outage.
        case 400...499, 596: return .invalidRequest(code: code)
        case 500...599: return .serviceUnavailable(status: status)
        default: return .unexpectedResponse
        }
    }

    /// TomTom says `message` "always contains an error code" and recommends substring matching,
    /// so an engine code found there wins over a generic `code`.
    static func detailedCode(in body: Data, key: TomTomAPIKey) -> String? {
        guard let detail = (try? JSONDecoder().decode(ErrorBody.self, from: body))?.detailedError else { return nil }
        let code = detail.code?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolved: String?
        if let code, engineCodes.contains(code) {
            resolved = code
        } else if let message = detail.message, let found = engineCodes.first(where: { message.contains($0) }) {
            resolved = found
        } else {
            resolved = code
        }
        guard let resolved, !resolved.isEmpty, resolved.count <= 64,
              resolved.unicodeScalars.allSatisfy({ URLText.isUnreserved($0) && $0 != "~" }),
              !resolved.contains(key.rawValue) else { return nil }
        return resolved
    }

    private struct ErrorBody: Decodable {
        struct Detail: Decodable {
            let code: String?
            let message: String?
        }

        let detailedError: Detail?
    }
}
