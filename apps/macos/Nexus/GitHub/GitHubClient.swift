import Foundation

nonisolated protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

nonisolated struct URLSessionTransport: HTTPTransport {
    var session: URLSession = .shared

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }
}

nonisolated struct GraphQLResult<Payload: Sendable>: Sendable {
    let data: Payload
    /// Errors in a response that still has data, such as a search that
    /// skipped the repos of an organization that enforces SAML.
    let partialErrors: [String]
}

extension GraphQLResult: Equatable where Payload: Equatable {}

nonisolated struct GitHubClient: Sendable {
    static let graphQLEndpoint = URL(string: "https://api.github.com/graphql")!

    var transport: any HTTPTransport = URLSessionTransport()

    func graphQL<Variables: Encodable & Sendable, Response: Decodable & Sendable>(
        _ query: String,
        variables: Variables,
        token: String,
        as _: Response.Type = Response.self
    ) async throws -> GraphQLResult<Response> {
        var request = URLRequest(url: Self.graphQLEndpoint, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Nexus", forHTTPHeaderField: "User-Agent")
        request.httpBody = try JSONEncoder().encode(GraphQLRequest(query: query, variables: variables))

        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch {
            if isCancellation(error) || Task.isCancelled { throw CancellationError() }
            throw GitHubError.network(error.localizedDescription)
        }
        return try Self.decode(data, response: response)
    }

    static func decode<Response: Decodable & Sendable>(_ data: Data, response: HTTPURLResponse) throws -> GraphQLResult<Response> {
        switch response.statusCode {
        case 200 ..< 300:
            break
        case 401:
            throw GitHubError.notLoggedIn
        case 502 ... 504:
            throw GitHubError.unavailable(status: response.statusCode)
        default:
            let message = (try? JSONDecoder().decode(RESTError.self, from: data))?.message
            throw GitHubError.api("GitHub returned HTTP \(response.statusCode)" + (message.map { ": \($0)" } ?? "."))
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let envelope: GraphQLResponse<Response>
        do {
            envelope = try decoder.decode(GraphQLResponse<Response>.self, from: data)
        } catch {
            throw GitHubError.api("GitHub sent a response Nexus couldn't read.")
        }
        if let result = envelope.data {
            return GraphQLResult(data: result, partialErrors: (envelope.errors ?? []).map(\.message))
        }
        throw GitHubError.api(envelope.errors?.first?.message ?? "GitHub sent an empty response.")
    }
}

/// What to send back to GitHub so it can answer 304 Not Modified. GitHub
/// leaves out `Last-Modified` on some responses, such as an empty
/// `/notifications`, but always sends an `ETag`, so keep both.
nonisolated struct CacheValidators: Equatable, Sendable {
    var lastModified: String?
    var etag: String?
}

/// A REST `GET` response. A 304 has no body and, as GitHub documents, doesn't
/// count against the rate limit.
nonisolated struct RESTResponse: Equatable, Sendable {
    let body: Data?
    let validators: CacheValidators
    /// In seconds.
    let pollInterval: Int?

    var isNotModified: Bool { body == nil }
}

nonisolated extension GitHubClient {
    static let restBase = URL(string: "https://api.github.com")!
    /// The most that GitHub puts on a page of a REST list.
    static let maxPageSize = 100

    func get(_ url: URL, token: String, validators: CacheValidators? = nil) async throws -> RESTResponse {
        // Without this, URLSession can answer from its own cache and turn
        // GitHub's 304 into a 200 with an old body.
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("Nexus", forHTTPHeaderField: "User-Agent")
        if let lastModified = validators?.lastModified {
            request.setValue(lastModified, forHTTPHeaderField: "If-Modified-Since")
        }
        if let etag = validators?.etag {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }

        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch {
            if isCancellation(error) || Task.isCancelled { throw CancellationError() }
            throw GitHubError.network(error.localizedDescription)
        }
        let pollInterval = response.value(forHTTPHeaderField: "X-Poll-Interval").flatMap { Int($0) }
        let received = CacheValidators(
            lastModified: response.value(forHTTPHeaderField: "Last-Modified"),
            etag: response.value(forHTTPHeaderField: "ETag")
        )
        switch response.statusCode {
        case 304:
            let kept = CacheValidators(
                lastModified: received.lastModified ?? validators?.lastModified,
                etag: received.etag ?? validators?.etag
            )
            return RESTResponse(body: nil, validators: kept, pollInterval: pollInterval)
        case 200 ..< 300:
            return RESTResponse(body: data, validators: received, pollInterval: pollInterval)
        case 401:
            throw GitHubError.notLoggedIn
        case 502 ... 504:
            throw GitHubError.unavailable(status: response.statusCode)
        default:
            let message = (try? JSONDecoder().decode(RESTError.self, from: data))?.message
            throw GitHubError.api("GitHub returned HTTP \(response.statusCode)" + (message.map { ": \($0)" } ?? "."))
        }
    }

    func get<Response: Decodable & Sendable>(_ url: URL, token: String, as _: Response.Type = Response.self) async throws -> Response {
        let response = try await get(url, token: token)
        return try Self.decodeREST(response.body ?? Data())
    }

    /// Every page of a list. The first page that isn't full is the last one.
    func getAll<Item: Decodable & Sendable>(_ url: URL, token: String) async throws -> [Item] {
        var items: [Item] = []
        for number in 1... {
            let query = [URLQueryItem(name: "per_page", value: "\(Self.maxPageSize)"), URLQueryItem(name: "page", value: "\(number)")]
            let page: [Item] = try await get(url.appending(queryItems: query), token: token)
            items += page
            if page.count < Self.maxPageSize { break }
        }
        return items
    }

    func post<Body: Encodable & Sendable, Response: Decodable & Sendable>(
        _ body: Body, to url: URL, token: String, as _: Response.Type = Response.self
    ) async throws -> Response {
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("Nexus", forHTTPHeaderField: "User-Agent")
        request.httpBody = try JSONEncoder().encode(body)

        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch {
            if isCancellation(error) || Task.isCancelled { throw CancellationError() }
            throw GitHubError.network(error.localizedDescription)
        }
        switch response.statusCode {
        case 200 ..< 300:
            return try Self.decodeREST(data)
        case 401:
            throw GitHubError.notLoggedIn
        case 502 ... 504:
            throw GitHubError.unavailable(status: response.statusCode)
        default:
            let error = try? JSONDecoder().decode(RESTError.self, from: data)
            let detail = error?.errors?.lazy.compactMap(\.message).first ?? error?.message
            throw GitHubError.api("GitHub returned HTTP \(response.statusCode)" + (detail.map { ": \($0)" } ?? "."))
        }
    }

    static func decodeREST<Response: Decodable>(_ data: Data, as _: Response.Type = Response.self) throws -> Response {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode(Response.self, from: data)
        } catch {
            throw GitHubError.api("GitHub sent a response Nexus couldn't read.")
        }
    }
}

private nonisolated struct GraphQLRequest<Variables: Encodable>: Encodable {
    let query: String
    let variables: Variables
}

private nonisolated struct GraphQLResponse<Payload: Decodable>: Decodable {
    let data: Payload?
    let errors: [GraphQLError]?
}

private nonisolated struct GraphQLError: Decodable {
    let message: String
}

private nonisolated struct RESTError: Decodable {
    /// What a 422 says about a field, which `message` doesn't. GitHub sends a
    /// plain string for some.
    struct Detail: Decodable {
        let message: String?

        enum CodingKeys: CodingKey { case message }

        init(from decoder: any Decoder) throws {
            if let text = try? decoder.singleValueContainer().decode(String.self) {
                message = text
            } else {
                message = try decoder.container(keyedBy: CodingKeys.self).decodeIfPresent(String.self, forKey: .message)
            }
        }
    }

    let message: String
    let errors: [Detail]?
}
