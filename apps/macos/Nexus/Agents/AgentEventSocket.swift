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

/// Listens on a Unix domain socket that only the current user can reach, and
/// hands each connection's bytes to `onMessage`. A connection is one message:
/// the client writes it and closes. Messages over `maxBytes`, from another
/// user, or that take longer than `readTimeout` are dropped.
nonisolated final class AgentEventSocket: @unchecked Sendable {
    // @unchecked: `listener` and `source` change only on `queue`.
    static let maxConnections = 32

    let url: URL
    private let maxBytes: Int
    private let readTimeout: Duration
    private let onMessage: @Sendable (Data) -> Void
    private let queue = DispatchQueue(label: "com.pmpp.Nexus.agent-events")
    private let openConnections = Mutex(0)
    private var source: (any DispatchSourceRead)?

    init(url: URL, maxBytes: Int = AgentMessage.maxBytes, readTimeout: Duration = .seconds(1), onMessage: @escaping @Sendable (Data) -> Void) {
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
        guard Darwin.listen(fd, 64) == 0 else {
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
        while true {
            let client = accept(listener, nil, nil)
            guard client >= 0 else { return }
            guard isSameUser(client), reserveConnection() else {
                close(client)
                continue
            }
            DispatchQueue.global(qos: .utility).async { [self] in
                defer {
                    close(client)
                    openConnections.withLock { $0 -= 1 }
                }
                if let data = read(client) { onMessage(data) }
            }
        }
    }

    private func isSameUser(_ client: Int32) -> Bool {
        var uid: uid_t = 0
        var gid: gid_t = 0
        return getpeereid(client, &uid, &gid) == 0 && uid == getuid()
    }

    private func reserveConnection() -> Bool {
        openConnections.withLock { count in
            guard count < Self.maxConnections else { return false }
            count += 1
            return true
        }
    }

    private func read(_ client: Int32) -> Data? {
        // Accepted sockets inherit the listener's O_NONBLOCK on Darwin.
        _ = fcntl(client, F_SETFL, fcntl(client, F_GETFL) & ~O_NONBLOCK)
        var on: Int32 = 1
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        let timeout = readTimeout.components
        var interval = timeval(tv_sec: Int(timeout.seconds), tv_usec: Int32(timeout.attoseconds / 1_000_000_000_000))
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &interval, socklen_t(MemoryLayout<timeval>.size))

        let deadline = ContinuousClock.now + readTimeout
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1 << 16)
        while ContinuousClock.now < deadline {
            let count = buffer.withUnsafeMutableBytes { Darwin.read(client, $0.baseAddress, $0.count) }
            if count == 0 { return data }
            if count < 0 {
                if errno == EINTR { continue }
                return nil
            }
            data.append(contentsOf: buffer[0 ..< count])
            if data.count > maxBytes { return nil }
        }
        return nil
    }
}
