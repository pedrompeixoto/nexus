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

    @Test func doesNotWaitForABackgroundChildHoldingThePipe() async throws {
        let start = ContinuousClock.now
        let status = try await SystemProcessRunner().stream(
            URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "sleep 5 & echo started"],
            environment: [:],
            currentDirectory: URL(fileURLWithPath: "/")
        ) { _ in }
        #expect(status == 0)
        #expect(ContinuousClock.now - start < .seconds(4))
    }
}

private final class Chunks: Sendable {
    private let data = Mutex(Data())

    var text: String { data.withLock { String(decoding: $0, as: UTF8.self) } }

    func append(_ chunk: Data) {
        data.withLock { $0.append(chunk) }
    }
}
