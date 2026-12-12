import Foundation

/// Sends HTTP requests. A protocol so tests can stand in for the network.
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

/// A GraphQL response's `data`, plus the messages of any `errors` GitHub sent
/// alongside it.
nonisolated struct GraphQLResult<Payload: Sendable>: Sendable {
    let data: Payload
    /// Errors in a response that still has data: a partial success, such as
    /// a search that skipped the repos of an organization that enforces SAML.
    let partialErrors: [String]
}

extension GraphQLResult: Equatable where Payload: Equatable {}

/// A small client for GitHub's GraphQL API. Every failure comes out as a
/// `GitHubError`.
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
            throw GitHubError.network(error.localizedDescription)
        }
        return try Self.decode(data, response: response)
    }

    /// Turns a GraphQL response into its `data`, or into a `GitHubError`.
    ///
    /// A response with both `data` and `errors` is a partial success: it
    /// returns the data and keeps the error messages, so the caller can say
    /// that some results are missing.
    static func decode<Response: Decodable & Sendable>(_ data: Data, response: HTTPURLResponse) throws -> GraphQLResult<Response> {
        switch response.statusCode {
        case 200 ..< 300:
            break
        case 401:
            throw GitHubError.notLoggedIn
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
    let message: String
}
