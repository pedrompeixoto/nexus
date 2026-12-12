import Foundation

nonisolated struct ProcessResult: Sendable, Equatable {
    var exitCode: Int32
    var standardOutput: Data
}

nonisolated protocol ProcessRunning: Sendable {
    func run(_ executable: URL, arguments: [String], environment: [String: String]) async throws -> ProcessResult
}

/// Cancelling the task stops the process.
nonisolated struct SystemProcessRunner: ProcessRunning {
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
        let data = await withTaskCancellationHandler {
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return data
        } onCancel: {
            child.terminate()
        }
        try Task.checkCancellation()
        return ProcessResult(exitCode: process.terminationStatus, standardOutput: data)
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
