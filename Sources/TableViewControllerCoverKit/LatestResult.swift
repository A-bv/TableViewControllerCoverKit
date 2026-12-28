import Foundation

/// Runs slow work and applies only the newest result: one that a later `run` has superseded is
/// dropped, even when it finishes last.
@MainActor
final class LatestResult {

    /// Does the work on whatever thread calls it, and returns the step that delivers the result.
    typealias Job = @Sendable () -> (@MainActor @Sendable () -> Void)
    /// Decides where a job runs and when its result is delivered.
    typealias Runner = @MainActor (@escaping Job) -> Void

    /// Works off the main thread, then delivers on the main actor.
    static let offMain: Runner = { job in
        DispatchQueue.global(qos: .userInitiated).async {
            let deliver = job()
            Task { @MainActor in deliver() }
        }
    }

    private var generation = 0

    func run<Value: Sendable>(
        on runner: Runner,
        _ work: @escaping @Sendable () -> Value,
        apply: @escaping @MainActor (Value) -> Void
    ) {
        generation += 1
        let started = generation
        // Holding self is safe: it keeps only a counter, never the jobs or their owner.
        let applyIfLatest: @MainActor @Sendable (Value) -> Void = { value in
            guard self.generation == started else { return }
            apply(value)
        }
        runner {
            let value = work()
            return { applyIfLatest(value) }
        }
    }
}
