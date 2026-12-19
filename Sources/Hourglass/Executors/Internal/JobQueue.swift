// SPDX-License-Identifier: Apache-2.0

/// The serial-executor laws as a pure value: one job at a time, in enqueue order.
///
/// Every executor in Hourglass that holds jobs itself (``ImmediateExecutor``, ``TestExecutor``,
/// ``UnimplementedExecutor``) is a thin effectful shell around this value: it keeps a `JobQueue`
/// behind a lock and runs whatever job a transition hands it. The transitions are plain `mutating`
/// functions, so the scheduling rules are testable with any `Job` type (an `Int` will do), with no
/// threads, tasks or executors involved.
///
/// `isRunning` is the *drainer* role: at most one caller holds it, and only the holder runs jobs.
/// That is what keeps a serial executor serial when jobs are enqueued from several threads, or from
/// inside a job that is running.
struct JobQueue<Job> {
    private(set) var pending: [Job] = []
    private(set) var isRunning = false
}

extension JobQueue: Sendable where Job: Sendable {}

extension JobQueue {
    /// Holds `job` without claiming the drainer role (a test executor waits to be drained).
    mutating func enqueue(_ job: Job) {
        pending.append(job)
    }

    /// Appends `job` and claims the drainer role if nobody holds it.
    ///
    /// - Returns: `true` when the caller became the drainer and must call ``handOff()`` until it
    ///   returns `nil`; `false` when a drainer is already running and will reach this job in order.
    mutating func push(_ job: Job) -> Bool {
        pending.append(job)
        defer { isRunning = true }
        return !isRunning
    }

    /// For the drainer: the next job, or `nil` once the queue is empty, which also gives up the role.
    mutating func handOff() -> Job? {
        isRunning = !pending.isEmpty
        return isRunning ? pending.removeFirst() : nil
    }

    /// Claims the drainer role for a single job: `nil` when nothing is pending or a job is running.
    /// Pair every non-`nil` result with ``release()`` once the job has run.
    mutating func claim() -> Job? {
        guard !isRunning, !pending.isEmpty else { return nil }
        isRunning = true
        return pending.removeFirst()
    }

    /// Gives up the drainer role taken by ``claim()``.
    mutating func release() {
        isRunning = false
    }
}
