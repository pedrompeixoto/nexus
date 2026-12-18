import Darwin
import Foundation
import Synchronization
import Testing
@testable import Nexus

/// A folder with a short path: a Unix socket's path must fit in 104 bytes.
func makeShortTemporaryFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("nx-\(UUID().uuidString.prefix(8))")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

final class MessageInbox: Sendable {
    private let messages = Mutex<[Data]>([])

    var received: [Data] { messages.withLock { $0 } }

    func append(_ data: Data, _ arrival: UInt64 = 0) { messages.withLock { $0.append(data) } }

    /// Returns as soon as `count` messages have arrived. A busy CI runner can
    /// take seconds to deliver one, so the default wait is long; a test that
    /// checks nothing arrives passes a short timeout.
    func waitForMessages(_ count: Int, timeout: Duration = .seconds(15)) async -> [Data] {
        let deadline = ContinuousClock.now + timeout
        while received.count < count, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        return received
    }
}

func connectClient(to socket: URL) throws -> Int32 {
    let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let path = socket.path(percentEncoded: false)
    withUnsafeMutableBytes(of: &address.sun_path) { buffer in
        buffer.copyBytes(from: path.utf8)
        buffer[path.utf8.count] = 0
    }
    let connected = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
    guard connected == 0 else {
        close(fd)
        throw POSIXError(.ECONNREFUSED)
    }
    var on: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    return fd
}

func sendRaw(_ data: Data, to socket: URL) throws {
    let fd = try connectClient(to: socket)
    defer { close(fd) }
    writeAll(data, to: fd)
}

func writeAll(_ data: Data, to fd: Int32) {
    data.withUnsafeBytes { buffer in
        var offset = 0
        while offset < buffer.count {
            let sent = Darwin.write(fd, buffer.baseAddress! + offset, buffer.count - offset)
            if sent <= 0 { break }
            offset += sent
        }
    }
}

/// Both ends of a connected Unix socket, standing in for an accepted
/// connection and the hook helper on its other end.
struct SocketPair: ~Copyable {
    let reader: Int32
    private(set) var writer: Int32

    init() throws {
        var fds: [Int32] = [0, 0]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0 else { throw POSIXError(.EMFILE) }
        reader = fds[0]
        writer = fds[1]
        var on: Int32 = 1
        setsockopt(writer, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    /// Like the hook helper: the message is complete once the sender closes its end.
    /// `shutdown` ends the stream at once. `close` alone can leave it open for a
    /// moment while another test is starting a process, which holds a copy of
    /// every descriptor.
    mutating func closeWriter() {
        shutdown(writer, SHUT_WR)
        close(writer)
        writer = -1
    }

    deinit {
        close(reader)
        if writer >= 0 { close(writer) }
    }
}

@Suite
struct AgentMessageReadTests {
    @Test func deliversAMessageThatArrivedWhileTheReaderWasPausedPastItsDeadline() throws {
        var pair = try SocketPair()
        let message = claudeMessage(claudePayload("Notification", ["notification_type": "permission_prompt", "message": "Claude needs your permission"]))
        writeAll(message, to: pair.writer)
        pair.closeWriter()
        // The reader set its deadline, then didn't run again until long after it.
        let deadline = ContinuousClock.now - .seconds(10)
        #expect(AgentEventSocket.readMessage(from: pair.reader, maxBytes: AgentMessage.maxBytes, deadline: deadline) == message)
    }

    @Test func cutsOffASenderThatHasNotFinishedByTheDeadline() throws {
        let pair = try SocketPair()
        writeAll(Data("claude-code\n{\"hook_event_name\":".utf8), to: pair.writer)
        let start = ContinuousClock.now
        #expect(AgentEventSocket.readMessage(from: pair.reader, maxBytes: AgentMessage.maxBytes, deadline: start + .milliseconds(200)) == nil)
        #expect(ContinuousClock.now - start >= .milliseconds(200))
    }

    @Test func rejectsAnOversizedMessageEvenWhenItHasFullyArrived() throws {
        var pair = try SocketPair()
        writeAll(Data(repeating: UInt8(ascii: "a"), count: 1025), to: pair.writer)
        pair.closeWriter()
        #expect(AgentEventSocket.readMessage(from: pair.reader, maxBytes: 1024, deadline: .now + .seconds(15)) == nil)
    }
}

@Suite(.serialized)
struct AgentEventSocketTests {
    @Test func receivesAMessageOnASocketOnlyTheUserCanOpen() async throws {
        let folder = try makeShortTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let inbox = MessageInbox()
        let socket = AgentEventSocket(url: folder.appendingPathComponent("agents.sock"), onMessage: inbox.append)
        try socket.start()
        defer { socket.stop() }

        let attributes = try FileManager.default.attributesOfItem(atPath: socket.url.path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)

        let message = claudeMessage(claudePayload("Stop"))
        try sendRaw(message, to: socket.url)
        #expect(await inbox.waitForMessages(1) == [message])
    }

    @Test func dropsOversizedMessages() async throws {
        let folder = try makeShortTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let inbox = MessageInbox()
        let socket = AgentEventSocket(url: folder.appendingPathComponent("agents.sock"), maxBytes: 1024, onMessage: inbox.append)
        try socket.start()
        defer { socket.stop() }

        let largest = Data(repeating: UInt8(ascii: "b"), count: 1024)
        try sendRaw(Data(repeating: UInt8(ascii: "a"), count: 1025), to: socket.url)
        try sendRaw(Data(repeating: UInt8(ascii: "a"), count: 4096), to: socket.url)
        try sendRaw(largest, to: socket.url)
        #expect(await inbox.waitForMessages(1) == [largest])
        #expect(await inbox.waitForMessages(2, timeout: .milliseconds(300)) == [largest])
    }

    @Test func deliversAnEventThatArrivesWhileEveryConnectionIsTaken() async throws {
        let folder = try makeShortTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let inbox = MessageInbox()
        let socket = AgentEventSocket(url: folder.appendingPathComponent("agents.sock"), onMessage: inbox.append)
        try socket.start()
        defer { socket.stop() }

        var silent: [Int32] = []
        defer { silent.forEach { close($0) } }
        for _ in 0 ..< AgentEventSocket.maxConnections {
            silent.append(try connectClient(to: socket.url))
        }
        let message = claudeMessage(claudePayload("Stop"))
        try sendRaw(message, to: socket.url)
        #expect(await inbox.waitForMessages(1) == [message])
    }

    @Test func numbersConnectionsInTheOrderTheyConnect() async throws {
        let folder = try makeShortTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let arrivals = Mutex<[String: UInt64]>([:])
        let socket = AgentEventSocket(url: folder.appendingPathComponent("agents.sock")) { data, arrival in
            arrivals.withLock { $0[String(decoding: data, as: UTF8.self)] = arrival }
        }
        try socket.start()
        defer { socket.stop() }

        func waitFor(_ message: String) async {
            let deadline = ContinuousClock.now + .seconds(15)
            while arrivals.withLock({ $0[message] }) == nil, ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(10))
            }
        }
        // The first client connects first but finishes sending last.
        let first = try connectClient(to: socket.url)
        defer { close(first) }
        writeAll(Data("first".utf8), to: first)
        try sendRaw(Data("second".utf8), to: socket.url)
        await waitFor("second")
        shutdown(first, SHUT_WR)
        await waitFor("first")
        let (firstArrival, secondArrival) = arrivals.withLock { ($0["first"], $0["second"]) }
        #expect(try #require(firstArrival) < #require(secondArrival))
    }

    @Test func stopsAndRemovesTheSocketWhileEveryConnectionIsTaken() throws {
        let folder = try makeShortTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let socket = AgentEventSocket(url: folder.appendingPathComponent("agents.sock"), readTimeout: .seconds(30)) { _, _ in }
        try socket.start()

        var silent: [Int32] = []
        defer { silent.forEach { close($0) } }
        for _ in 0 ... AgentEventSocket.maxConnections {
            silent.append(try connectClient(to: socket.url))
        }
        let start = ContinuousClock.now
        while !socket.isAcceptingPaused, ContinuousClock.now - start < .seconds(15) {
            usleep(10_000)
        }
        #expect(socket.isAcceptingPaused)
        socket.stop()
        #expect(!FileManager.default.fileExists(atPath: socket.url.path))
    }

    @Test(arguments: [false, true])
    func cutsOffAClientThatNeverFinishes(trickling: Bool) async throws {
        let folder = try makeShortTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let inbox = MessageInbox()
        let readTimeout = Duration.milliseconds(300)
        let socket = AgentEventSocket(url: folder.appendingPathComponent("agents.sock"), readTimeout: readTimeout, onMessage: inbox.append)
        try socket.start()
        defer { socket.stop() }

        let start = ContinuousClock.now
        let client = try connectClient(to: socket.url)
        defer { close(client) }
        writeAll(Data("claude-code\n".utf8), to: client)
        var closedByNexus = false
        while !closedByNexus, ContinuousClock.now - start < .seconds(15) {
            if trickling { writeAll(Data("{".utf8), to: client) }
            var poller = pollfd(fd: client, events: Int16(POLLIN), revents: 0)
            if poll(&poller, 1, 50) > 0 {
                var byte: UInt8 = 0
                closedByNexus = Darwin.read(client, &byte, 1) <= 0
            }
        }
        #expect(closedByNexus)
        #expect(ContinuousClock.now - start >= readTimeout)
        #expect(await inbox.waitForMessages(1, timeout: .milliseconds(300)).isEmpty)
    }

    @Test func replacesAStaleSocketFileAndRemovesItOnStop() throws {
        let folder = try makeShortTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("agents.sock")
        FileManager.default.createFile(atPath: url.path, contents: Data("stale".utf8))
        let socket = AgentEventSocket(url: url) { _, _ in }
        try socket.start()
        socket.stop()
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func refusesAPathThatDoesNotFit() {
        let url = URL(fileURLWithPath: "/tmp/" + String(repeating: "x", count: 120) + "/agents.sock")
        let socket = AgentEventSocket(url: url) { _, _ in }
        #expect(throws: AgentSocketError.pathTooLong) { try socket.start() }
    }
}

/// Runs the hook helper that's bundled in the app under test, from a copy in
/// a temporary folder, since it looks for the socket next to itself.
@Suite(.serialized)
struct HookHelperTests {
    struct Run {
        var exitCode: Int32
        var output: Data
        var duration: Duration
    }

    static var bundledHelper: URL {
        Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/nexus-hook")
    }

    private func run(_ helper: URL, arguments: [String] = ["claude-code"], input: Data) throws -> Run {
        let process = Process()
        process.executableURL = helper
        process.arguments = arguments
        let stdin = Pipe()
        let output = Pipe()
        process.standardInput = stdin
        process.standardOutput = output
        process.standardError = output
        // The helper can exit without reading its input. Writing to it then must
        // fail, not stop the test run with SIGPIPE.
        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        let start = ContinuousClock.now
        try process.run()
        try? stdin.fileHandleForWriting.write(contentsOf: input)
        try stdin.fileHandleForWriting.close()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return Run(exitCode: process.terminationStatus, output: data, duration: ContinuousClock.now - start)
    }

    private func installedHelper() throws -> URL {
        let folder = try makeShortTemporaryFolder()
        let helper = folder.appendingPathComponent("nexus-hook")
        try FileManager.default.copyItem(at: Self.bundledHelper, to: helper)
        return helper
    }

    @Test func exitsAtOnceWithNoOutputWhenNexusIsNotListening() throws {
        let helper = try installedHelper()
        defer { try? FileManager.default.removeItem(at: helper.deletingLastPathComponent()) }
        // macOS checks a new executable the first time it runs, which can take
        // longer than the limit below.
        _ = try run(helper, input: claudePayload("PreToolUse"))
        let result = try run(helper, input: claudePayload("PreToolUse"))
        #expect(result.exitCode == 0)
        #expect(result.output.isEmpty)
        #expect(result.duration < .milliseconds(500))
    }

    @Test func sendsThePayloadToNexus() async throws {
        let helper = try installedHelper()
        let folder = helper.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: folder) }
        let inbox = MessageInbox()
        let socket = AgentEventSocket(url: folder.appendingPathComponent("agents.sock"), onMessage: inbox.append)
        try socket.start()
        defer { socket.stop() }

        let payload = claudePayload("Notification", ["notification_type": "permission_prompt", "message": "Claude needs your permission"])
        let result = try run(helper, input: payload)
        #expect(result.exitCode == 0)
        #expect(result.output.isEmpty)
        let received = await inbox.waitForMessages(1)
        #expect(received == [claudeMessage(payload)])
        let event = try AgentMessage.decode(try #require(received.first), receivedAt: Date())
        #expect(event?.kind == .needsInput)
    }

    @Test func sendsNothingForAMissingOrInvalidSource() async throws {
        let helper = try installedHelper()
        let folder = helper.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: folder) }
        let inbox = MessageInbox()
        let socket = AgentEventSocket(url: folder.appendingPathComponent("agents.sock"), onMessage: inbox.append)
        try socket.start()
        defer { socket.stop() }

        for arguments in [[], ["Bad Source"], ["../x"]] {
            let result = try run(helper, arguments: arguments, input: claudePayload("Stop"))
            #expect(result.exitCode == 0)
            #expect(result.output.isEmpty)
        }
        #expect(await inbox.waitForMessages(1, timeout: .milliseconds(300)).isEmpty)
    }
}
