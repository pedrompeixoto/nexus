import Darwin
import Foundation
import Synchronization

nonisolated enum AgentSocketError: Error, Equatable {
    case pathTooLong
    case system(String, Int32)

    var message: String {
        switch self {
        case .pathTooLong: "The socket's path is too long."
        case let .system(call, code): "\(call) failed: \(String(cString: strerror(code)))."
        }
    }
}

/// A connection is one message: the client writes it and closes.
///
/// At most `maxConnections` are read at once. Past that, new connections wait
/// in the listen backlog, unread but not refused, until a reader finishes.
/// A client that connects once the backlog is full too gets ECONNREFUSED
/// before it can send anything.
///
/// Connections are read in parallel, so messages can finish out of order.
/// Each comes with its arrival: a number that grows with every connection
/// accepted, in this process, in the order the clients connected.
nonisolated final class AgentEventSocket: @unchecked Sendable {
    // @unchecked: `source`, `openConnections` and `acceptingPaused` change only on `queue`.
    static let maxConnections = 32
    /// Shared by every socket, so a restarted listener keeps counting up.
    private static let arrivals = Atomic<UInt64>(0)

    let url: URL
    private let maxBytes: Int
    private let readTimeout: Duration
    private let onMessage: @Sendable (_ message: Data, _ arrival: UInt64) -> Void
    private let queue = DispatchQueue(label: "com.pmpp.Nexus.agent-events")
    private var source: (any DispatchSourceRead)?
    private var openConnections = 0
    private var acceptingPaused = false

    init(url: URL, maxBytes: Int = AgentMessage.maxBytes, readTimeout: Duration = .seconds(1), onMessage: @escaping @Sendable (_ message: Data, _ arrival: UInt64) -> Void) {
        self.url = url
        self.maxBytes = maxBytes
        self.readTimeout = readTimeout
        self.onMessage = onMessage
    }

    func start() throws(AgentSocketError) {
        let result: Result<Void, AgentSocketError> = queue.sync {
            do throws(AgentSocketError) {
                try listen()
                return .success(())
            } catch {
                return .failure(error)
            }
        }
        try result.get()
    }

    func stop() {
        queue.sync {
            source?.cancel()
            // A suspended source runs its cancel handler only once resumed.
            if acceptingPaused { source?.resume() }
            acceptingPaused = false
            source = nil
        }
        // The cancel handler, which closes and removes the socket, runs on `queue` after the cancel.
        queue.sync {}
    }

    private func listen() throws(AgentSocketError) {
        guard source == nil else { return }
        let folder = url.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } catch {
            throw .system("mkdir", Int32((error as NSError).code))
        }

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let path = url.path(percentEncoded: false)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard path.utf8.count < capacity else { throw .pathTooLong }
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.copyBytes(from: path.utf8)
            buffer[path.utf8.count] = 0
        }

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw .system("socket", errno) }
        // bind fails while the socket file of an earlier run is still there.
        unlink(path)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard bound == 0 else {
            let code = errno
            close(fd)
            throw .system("bind", code)
        }
        chmod(path, 0o600)
        guard Darwin.listen(fd, SOMAXCONN) == 0 else {
            let code = errno
            close(fd)
            unlink(path)
            throw .system("listen", code)
        }
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in self?.acceptAll(fd) }
        source.setCancelHandler {
            close(fd)
            unlink(path)
        }
        self.source = source
        source.resume()
    }

    private func acceptAll(_ listener: Int32) {
        while openConnections < Self.maxConnections {
            let client = accept(listener, nil, nil)
            guard client >= 0 else { return }
            guard isSameUser(client) else {
                close(client)
                continue
            }
            openConnections += 1
            // The backlog is first in, first out, so this is the order the clients connected in.
            let arrival = Self.arrivals.wrappingAdd(1, ordering: .relaxed).newValue
            // A message is a few KB that can drive a "Needs me" alert: read it
            // ahead of background work, which `.utility` waits behind on a busy Mac.
            DispatchQueue.global(qos: .userInitiated).async { [self] in
                if let data = read(client) { onMessage(data, arrival) }
                close(client)
                queue.async { self.connectionClosed() }
            }
        }
        // Leave the rest in the backlog, so a slow or silent client delays an
        // event that has arrived instead of getting it dropped.
        source?.suspend()
        acceptingPaused = true
    }

    /// Whether new connections are waiting in the backlog because every slot is taken.
    var isAcceptingPaused: Bool { queue.sync { acceptingPaused } }

    private func connectionClosed() {
        openConnections -= 1
        guard acceptingPaused, let source else { return }
        acceptingPaused = false
        source.resume()
    }

    private func isSameUser(_ client: Int32) -> Bool {
        var uid: uid_t = 0
        var gid: gid_t = 0
        return getpeereid(client, &uid, &gid) == 0 && uid == getuid()
    }

    private func read(_ client: Int32) -> Data? {
        Self.readMessage(from: client, maxBytes: maxBytes, deadline: ContinuousClock.now + readTimeout)
    }

    /// Reads one message: everything the client sends before it closes its end.
    /// Returns nil if the message grows past `maxBytes`, or if the client is
    /// still sending at `deadline`. The deadline is checked only when there's
    /// nothing left to read, so a message that has fully arrived is delivered
    /// however long this thread was paused, and the work done after the
    /// deadline is bounded by `maxBytes`.
    static func readMessage(from client: Int32, maxBytes: Int, deadline: ContinuousClock.Instant) -> Data? {
        // Accepted sockets inherit the listener's O_NONBLOCK on Darwin; set it
        // anyway, since `poll` below does the waiting.
        _ = fcntl(client, F_SETFL, fcntl(client, F_GETFL) | O_NONBLOCK)
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1 << 16)
        while true {
            let count = buffer.withUnsafeMutableBytes { Darwin.read(client, $0.baseAddress, $0.count) }
            if count == 0 { return data }
            if count > 0 {
                data.append(contentsOf: buffer[0 ..< count])
                if data.count > maxBytes { return nil }
                continue
            }
            switch errno {
            case EINTR:
                continue
            case EAGAIN:
                let left = deadline - ContinuousClock.now
                guard left > .zero else { return nil }
                // Whether poll finds data, times out or is interrupted, the next
                // read finds out what's waiting.
                var poller = pollfd(fd: client, events: Int16(POLLIN), revents: 0)
                _ = poll(&poller, 1, Int32((min(left, .seconds(1)) / .milliseconds(1)).rounded(.up)))
            default:
                return nil
            }
        }
    }
}
