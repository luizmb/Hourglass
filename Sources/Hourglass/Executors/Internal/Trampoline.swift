// SPDX-License-Identifier: Apache-2.0

/// Runs jobs inline on the enqueuing thread while keeping them serial.
///
/// The first enqueuer becomes the drainer and runs jobs until the queue is empty. A job enqueued
/// meanwhile, from another thread or from inside the running job, is appended and run by that
/// drainer after the current job, so two jobs never overlap and order is preserved.
@available(macOS 14, iOS 17, tvOS 17, watchOS 10, visionOS 1, *)
struct Trampoline: Sendable {
    private let queue = Locked(JobQueue<UnownedJob>())

    /// - Parameters:
    ///   - job: The job to run.
    ///   - executor: The executor the job belongs to: the runtime must see it as the current one.
    func enqueue(_ job: UnownedJob, on executor: UnownedSerialExecutor) {
        if queue.withLock({ $0.push(job) }) {
            drain(on: executor)
        }
    }

    private func drain(on executor: UnownedSerialExecutor) {
        while let job = queue.withLock({ $0.handOff() }) {
            job.runSynchronously(on: executor)
        }
    }
}
