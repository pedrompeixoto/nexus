import Foundation
import Observation

nonisolated enum DotfilesStepStatus: Equatable, Sendable {
    case waiting, running, done, failed, notRun
}

nonisolated struct DotfilesRun: Equatable, Codable, Sendable {
    var finishedAt: Date
    var outcome: DotfilesOutcome
    var syncMode: DotfilesSyncMode?
}

@Observable
final class DotfilesModel {
    static let lastRunKey = "dotfilesLastRun"

    let settings: DotfilesSettings
    private(set) var isRunning = false
    private(set) var steps: [DotfilesStep: DotfilesStepStatus] = [:]
    private(set) var syncMode: DotfilesSyncMode?
    private(set) var log = DotfilesLog()
    private(set) var lastRun: DotfilesRun?

    @ObservationIgnored private let setup: DotfilesSetup
    @ObservationIgnored private let store: any SettingsStore
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var task: Task<Void, Never>?

    init(
        settings: DotfilesSettings,
        setup: DotfilesSetup = DotfilesSetup(),
        store: any SettingsStore = UserDefaults.standard,
        now: @escaping () -> Date = Date.init
    ) {
        self.settings = settings
        self.setup = setup
        self.store = store
        self.now = now
        lastRun = store.data(forKey: Self.lastRunKey).flatMap { try? JSONDecoder().decode(DotfilesRun.self, from: $0) }
    }

    var canRun: Bool { !isRunning && settings.config != nil }

    func start() {
        guard canRun else { return }
        task = Task { await run() }
    }

    func cancel() {
        task?.cancel()
    }

    func run() async {
        guard !isRunning, let config = settings.config else { return }
        isRunning = true
        defer { isRunning = false }
        log = DotfilesLog()
        syncMode = nil
        steps = Dictionary(uniqueKeysWithValues: DotfilesStep.allCases.map { ($0, .waiting) })

        let (events, continuation) = AsyncStream.makeStream(of: DotfilesEvent.self)
        let setup = setup
        let work = Task {
            defer { continuation.finish() }
            return try? await setup.run(config) { continuation.yield($0) }
        }
        let outcome = await withTaskCancellationHandler {
            for await event in events { apply(event) }
            return await work.value
        } onCancel: {
            work.cancel()
        }

        guard let outcome, !Task.isCancelled else {
            for (step, status) in steps where status == .running || status == .waiting {
                steps[step] = .notRun
            }
            return
        }
        finish(with: outcome)
    }

    private func apply(_ event: DotfilesEvent) {
        switch event {
        case let .stepStarted(step):
            for (other, status) in steps where status == .running { steps[other] = .done }
            steps[step] = .running
        case let .syncMode(mode):
            syncMode = mode
        case let .command(command):
            log.appendCommand(command)
        case let .output(data):
            log.appendOutput(data)
        }
    }

    private func finish(with outcome: DotfilesOutcome) {
        switch outcome {
        case .succeeded:
            for step in DotfilesStep.allCases { steps[step] = .done }
        case let .failed(failedStep, _):
            var reached = false
            for step in DotfilesStep.allCases {
                if step == failedStep {
                    steps[step] = .failed
                    reached = true
                } else {
                    steps[step] = reached ? .notRun : .done
                }
            }
        }
        let run = DotfilesRun(finishedAt: now(), outcome: outcome, syncMode: syncMode)
        lastRun = run
        if let data = try? JSONEncoder().encode(run) {
            store.set(data, forKey: Self.lastRunKey)
        }
    }
}
