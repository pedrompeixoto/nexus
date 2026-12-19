import Foundation
import Synchronization
import Testing
@testable import Nexus

struct StreamingProcessRunnerTests {
    @Test func streamsOutputAndErrorInOrderFromTheGivenFolder() async throws {
        let chunks = Chunks()
        let status = try await SystemProcessRunner().stream(
            URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "pwd; echo out; echo err >&2; cat; exit 4"],
            environment: [:],
            currentDirectory: URL(fileURLWithPath: "/usr")
        ) { chunks.append($0) }
        #expect(status == 4)
        #expect(chunks.text == "/usr\nout\nerr\n")
    }

    /// Looks at whether the child still runs rather than at the time taken,
    /// which depends on how busy the machine is.
    @Test func doesNotWaitForABackgroundChildHoldingThePipe() async throws {
        let chunks = Chunks()
        let status = try await SystemProcessRunner().stream(
            URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "sleep 60 & echo $!"],
            environment: [:],
            currentDirectory: URL(fileURLWithPath: "/")
        ) { chunks.append($0) }
        #expect(status == 0)
        let child = try #require(pid_t(chunks.text.trimmingCharacters(in: .whitespacesAndNewlines)))
        // Fails if the child is gone, so the runner waited for it.
        #expect(kill(child, SIGKILL) == 0)
    }
}

private final class Chunks: Sendable {
    private let data = Mutex(Data())

    var text: String { data.withLock { String(decoding: $0, as: UTF8.self) } }

    func append(_ chunk: Data) {
        data.withLock { $0.append(chunk) }
    }
}
