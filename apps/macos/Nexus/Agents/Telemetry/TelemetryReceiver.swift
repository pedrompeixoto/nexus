import Foundation
import Network

/// Takes OTLP logs over HTTP from agents on this Mac. It listens on the
/// loopback address only, so nothing on the network can reach it, and refuses
/// requests that come from a web page.
nonisolated final class TelemetryReceiver: @unchecked Sendable {
    // @unchecked: `listener`, `connections` and `isReady` change only on `queue`.
    static let path = "/v1/logs"
    /// Not OTLP's usual 4318, which another collector may be using.
    static let defaultPort: UInt16 = 47318
    static let maxBodyBytes = 32 << 20
    static let maxConnections = 256

    struct Failure: Error, Equatable {
        var message: String
    }

    private let port: UInt16
    private let onEvents: @Sendable ([TelemetryEvent]) -> Void
    private let queue = DispatchQueue(label: "com.pmpp.Nexus.telemetry", qos: .userInitiated)
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: NWConnection] = [:]

    /// Port 0 takes any free one, for tests.
    init(port: UInt16 = defaultPort, onEvents: @escaping @Sendable ([TelemetryEvent]) -> Void) {
        self.port = port
        self.onEvents = onEvents
    }

    /// Returns the port it listens on.
    @discardableResult
    func start() async throws(Failure) -> UInt16 {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: port) ?? .any)
        parameters.allowLocalEndpointReuse = true
        let listener: NWListener
        do {
            listener = try NWListener(using: parameters)
        } catch {
            throw Failure(message: Self.message(error, port: port))
        }
        let (states, continuation) = AsyncStream.makeStream(of: Result<UInt16, Failure>.self)
        let port = port
        listener.stateUpdateHandler = { [weak listener] state in
            switch state {
            case .ready:
                continuation.yield(.success(listener?.port?.rawValue ?? port))
                continuation.finish()
            case let .failed(error), let .waiting(error):
                continuation.yield(.failure(Failure(message: Self.message(error, port: port))))
                continuation.finish()
                listener?.cancel()
            case .cancelled:
                continuation.finish()
            default:
                break
            }
        }
        listener.newConnectionHandler = { [weak self] in self?.accept($0) }
        queue.sync { self.listener = listener }
        listener.start(queue: queue)
        for await result in states { return try result.get() }
        throw Failure(message: "The receiver was stopped.")
    }

    func stop() {
        queue.sync {
            listener?.cancel()
            listener = nil
            connections.values.forEach { $0.cancel() }
            connections = [:]
        }
    }

    private static func message(_ error: any Error, port: UInt16) -> String {
        if case let .posix(code) = error as? NWError, code == .EADDRINUSE {
            return "Another app is using port \(port). Quit it, then retry."
        }
        return error.localizedDescription
    }

    private func accept(_ connection: NWConnection) {
        guard connections.count < Self.maxConnections else {
            connection.cancel()
            return
        }
        let id = ObjectIdentifier(connection)
        connections[id] = connection
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed: connection.cancel()
            case .cancelled: self?.connections[id] = nil
            default: break
            }
        }
        connection.start(queue: queue)
        read(connection, HTTPRequestReader(maxBodyBytes: Self.maxBodyBytes))
    }

    private func read(_ connection: NWConnection, _ reader: HTTPRequestReader) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self] data, _, isComplete, error in
            guard let self else { return connection.cancel() }
            var reader = reader
            if let data { reader.append(data) }
            do throws(HTTPRequestReader.Failure) {
                while let request = try reader.next() { respond(to: request, on: connection) }
            } catch {
                send(error.status, on: connection, closes: true)
                return
            }
            if isComplete || error != nil {
                connection.cancel()
            } else {
                read(connection, reader)
            }
        }
    }

    private func respond(to request: HTTPRequest, on connection: NWConnection) {
        if let problem = Self.refusal(of: request) {
            send(problem, on: connection, closes: true)
            return
        }
        do {
            let events = try OTLPLogs.events(from: request.body, receivedAt: Date())
            if !events.isEmpty { onEvents(events) }
            send("200 OK", on: connection, closes: false)
        } catch {
            send("400 Bad Request", on: connection, closes: false)
        }
    }

    static func refusal(of request: HTTPRequest) -> String? {
        // A browser sends an Origin with every cross-site POST, and a page
        // whose own host name points at this Mac has that name as the Host.
        let host = request.headers["host"].map { $0.split(separator: ":").first.map(String.init) ?? "" }
        guard request.headers["origin"] == nil, host == "127.0.0.1" || host == "localhost" else { return "403 Forbidden" }
        guard request.path == path else { return "404 Not Found" }
        guard request.method == "POST" else { return "405 Method Not Allowed" }
        guard request.headers["content-type"]?.lowercased().hasPrefix("application/json") == true,
              request.headers["content-encoding"] == nil
        else { return "415 Unsupported Media Type" }
        return nil
    }

    private func send(_ status: String, on connection: NWConnection, closes: Bool) {
        let body = status.hasPrefix("200") ? "{}" : ""
        let response = "HTTP/1.1 \(status)\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\n"
            + (closes ? "Connection: close\r\n" : "") + "\r\n" + body
        connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in
            if closes { connection.cancel() }
        })
    }
}
