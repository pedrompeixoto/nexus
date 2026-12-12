import Foundation
import Synchronization

nonisolated struct TimeoutError: Error, Equatable {}

/// Runs `operation`, but gives up after `timeout`: throws `TimeoutError` and
/// cancels the operation. Returns as soon as the timeout passes, even if the
/// operation ignores cancellation and never finishes.
nonisolated func withTimeout<T: Sendable>(
    _ timeout: Duration,
    operation: @escaping @Sendable () async throws -> T
) async throws -> T {
    let race = Race<T>()
    return try await withCheckedThrowingContinuation { continuation in
        race.start(continuation)
        let work = Task {
            do {
                race.finish(.success(try await operation()))
            } catch {
                race.finish(.failure(error))
            }
        }
        let timer = Task {
            try await Task.sleep(for: timeout)
            if race.finish(.failure(TimeoutError())) {
                work.cancel()
            }
        }
        race.onFinish { timer.cancel() }
    }
}

/// Resumes a continuation once, with whichever result comes first.
private nonisolated final class Race<T: Sendable>: Sendable {
    private struct State {
        var continuation: CheckedContinuation<T, any Error>?
        var isFinished = false
        var onFinish: (@Sendable () -> Void)?
    }

    private let state = Mutex(State())

    func start(_ continuation: CheckedContinuation<T, any Error>) {
        state.withLock { $0.continuation = continuation }
    }

    /// Runs `action` once the race finishes, or now if it already has.
    func onFinish(_ action: @escaping @Sendable () -> Void) {
        let runNow = state.withLock { state in
            if state.isFinished { return true }
            state.onFinish = action
            return false
        }
        if runNow { action() }
    }

    /// Returns true if this result won the race.
    @discardableResult
    func finish(_ result: Result<T, any Error>) -> Bool {
        let (continuation, action) = state.withLock { state -> (CheckedContinuation<T, any Error>?, (@Sendable () -> Void)?) in
            guard !state.isFinished else { return (nil, nil) }
            state.isFinished = true
            defer { state.continuation = nil; state.onFinish = nil }
            return (state.continuation, state.onFinish)
        }
        guard let continuation else { return false }
        continuation.resume(with: result)
        action?()
        return true
    }
}
