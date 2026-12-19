import Foundation

nonisolated struct ProcessResult: Sendable, Equatable {
    var exitCode: Int32
    var standardOutput: Data
}

nonisolated protocol ProcessRunning: Sendable {
    func run(_ executable: URL, arguments: [String], environment: [String: String]) async throws -> ProcessResult
}

nonisolated protocol StreamingProcessRunning: Sendable {
    /// Sends standard output and standard error, interleaved as written, to
    /// `output` while the process runs, and returns its exit status.
    func stream(
        _ executable: URL,
        arguments: [String],
        environment: [String: String],
        currentDirectory: URL,
        output: @escaping @Sendable (Data) -> Void
    ) async throws -> Int32
}

nonisolated struct SystemProcessRunner: ProcessRunning, StreamingProcessRunning {
    /// Waits for the process on a thread of its own. Swift's tasks share about as
    /// many threads as there are cores, so waiting on those could hold up every
    /// other task, even the timeout that should stop the process.
    @concurrent
    func run(_ executable: URL, arguments: [String], environment: [String: String]) async throws -> ProcessResult {
        let child = Child(Process())
        let process = child.process
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let reader = output.fileHandleForReading
        let data = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                Thread.detachNewThread {
                    let data = reader.readDataToEndOfFile()
                    child.process.waitUntilExit()
                    continuation.resume(returning: data)
                }
            }
        } onCancel: {
            child.terminate()
        }
        try Task.checkCancellation()
        return ProcessResult(exitCode: process.terminationStatus, standardOutput: data)
    }

    @concurrent
    func stream(
        _ executable: URL,
        arguments: [String],
        environment: [String: String],
        currentDirectory: URL,
        output: @escaping @Sendable (Data) -> Void
    ) async throws -> Int32 {
        let child = Child(Process())
        let process = child.process
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = currentDirectory
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice

        let (chunks, chunksContinuation) = AsyncStream.makeStream(of: Data.self)
        let reader = pipe.fileHandleForReading
        reader.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                chunksContinuation.finish()
            } else {
                chunksContinuation.yield(data)
            }
        }
        let (exits, exitsContinuation) = AsyncStream.makeStream(of: Int32.self)
        process.terminationHandler = { process in
            exitsContinuation.yield(process.terminationStatus)
            exitsContinuation.finish()
        }
        do {
            try process.run()
        } catch {
            reader.readabilityHandler = nil
            throw error
        }

        let forwarding = Task {
            for await chunk in chunks { output(chunk) }
        }
        let status = await withTaskCancellationHandler {
            var iterator = exits.makeAsyncIterator()
            return await iterator.next() ?? -1
        } onCancel: {
            child.terminate()
        }
        // A background process the command started inherits the pipe and can
        // keep it open long after the command exits, so stop reading soon after.
        let stopReading = Task {
            try await Task.sleep(for: .seconds(1))
            reader.readabilityHandler = nil
            chunksContinuation.finish()
        }
        await forwarding.value
        stopReading.cancel()
        try Task.checkCancellation()
        return status
    }

    /// `@unchecked Sendable`: `Process.terminate()` is safe to call from any
    /// thread.
    private final class Child: @unchecked Sendable {
        let process: Process
        init(_ process: Process) { self.process = process }
        func terminate() {
            if process.isRunning { process.terminate() }
        }
    }
}
