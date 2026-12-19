// SPDX-License-Identifier: Apache-2.0

/// A serial executor that runs each job inline, on the thread that enqueues it.
///
/// The executor counterpart of ``ImmediateClock``: work isolated to it happens at once, with no
/// thread hop and no waiting, so tests that care about *what* the code does, not *where*, run fast.
///
/// It keeps serial-executor semantics: a job enqueued while another is running (from another thread,
/// or from inside the running job) is not run on top of it. It waits in order and runs as soon as the
/// current job returns, on the thread that was already running jobs.
///
/// ```swift
/// func answer<Place: Actor>(on place: isolated Place) -> Int { 42 }
///
/// let value = await answer(on: ImmediateActor.immediate)   // ran inline, no hop
/// ```
///
/// When you need to control *when* isolated work runs, use ``TestExecutor`` instead.
@available(macOS 14, iOS 17, tvOS 17, watchOS 10, visionOS 1, *)
public final class ImmediateExecutor: SerialExecutor, Sendable {
    private let trampoline = Trampoline()

    public init() {}

    public func enqueue(_ job: consuming ExecutorJob) {
        trampoline.enqueue(UnownedJob(job), on: asUnownedSerialExecutor())
    }
}
