// SPDX-License-Identifier: Apache-2.0

/// A serial executor that holds every job until the test runs it.
///
/// The executor counterpart of ``TestClock``: where `TestClock` makes *when* deterministic, a
/// `TestExecutor` makes *where* (and therefore *in what order*) deterministic. Nothing isolated to it
/// runs until you call ``runNext()``, ``runAll()`` or ``runUntilIdle()``, and jobs always run one at
/// a time, in the order they were enqueued.
///
/// ```swift
/// func answer<Place: Actor>(on place: isolated Place) -> Int { 42 }
///
/// let place = TestActor()
/// async let value = answer(on: place)
///
/// await place.executor.waitForJobs()   // the hop has been enqueued, not run
/// place.executor.runAll()              // now it runs, on the test's thread
/// #expect(await value == 42)
/// ```
///
/// Jobs run synchronously on the thread that drains them. A job that is already running is never
/// overlapped: calling ``runNext()`` while another call is running a job returns `false`.
@available(macOS 14, iOS 17, tvOS 17, watchOS 10, visionOS 1, *)
public final class TestExecutor: SerialExecutor, Sendable {
    private let queue = Locked(JobQueue<UnownedJob>())

    public init() {}

    public func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        queue.withLock { $0.enqueue(job) }
    }

    /// The number of jobs waiting to run.
    public var pendingCount: Int {
        queue.withLock { $0.pending.count }
    }

    /// Runs the oldest pending job.
    ///
    /// - Returns: `true` when a job ran; `false` when none was pending, or when another call is
    ///   running a job at this moment.
    @discardableResult
    public func runNext() -> Bool {
        queue.withLock { $0.claim() }.map(run) != nil
    }

    /// Runs pending jobs until none is left, including jobs enqueued while draining.
    ///
    /// - Returns: How many jobs ran.
    @discardableResult
    public func runAll() -> Int {
        var count = 0
        while runNext() {
            count += 1
        }
        return count
    }

    /// Suspends until at least `count` jobs are pending. Call it before ``runAll()`` so that work
    /// started from another task has had the chance to hop here.
    public func waitForJobs(count: Int = 1) async {
        while pendingCount < count {
            await Task.yield()
        }
    }

    /// Runs jobs, and keeps running jobs that arrive afterwards, until the executor stays idle for
    /// a generous number of scheduler yields.
    ///
    /// Use it for flows that hop here several times (here, elsewhere, back here) without counting
    /// the hops. Like ``TestClock/run()``, don't use it with work that re-enqueues itself forever.
    public func runUntilIdle() async {
        repeat {
            runAll()
        } while await hasJobWithinSettleBudget()
    }

    private func hasJobWithinSettleBudget() async -> Bool {
        for _ in 0 ..< 1000 {
            await Task.yield()
            if pendingCount > 0 { return true }
        }
        return false
    }

    private func run(_ job: UnownedJob) {
        job.runSynchronously(on: asUnownedSerialExecutor())
        queue.withLock { $0.release() }
    }
}
