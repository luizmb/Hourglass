// SPDX-License-Identifier: Apache-2.0

#if canImport(Darwin)
    import Foundation

    /// A serial executor that runs jobs on a run loop that is running.
    ///
    /// For APIs that report only on the run loop they are scheduled on, such as `NetService`. Swift
    /// Concurrency's threads never run their run loop, and neither does a command-line tool's async
    /// `main`, so code that schedules such an API must be isolated to a ``RunLoopActor`` whose run loop
    /// runs.
    ///
    /// - ``main``: the main run loop. Apps run it; a command-line tool's async `main` does not.
    /// - ``thread(name:)``: a dedicated thread that runs its run loop, for command-line tools and
    ///   servers. The thread starts with the first job, not when the executor is created.
    ///
    /// Apple platforms only: swift-corelibs-foundation doesn't offer `CFRunLoopPerformBlock`.
    @available(macOS 14, iOS 17, tvOS 17, watchOS 10, visionOS 1, *)
    public final class RunLoopExecutor: SerialExecutor, @unchecked Sendable {
        // @unchecked: `CFRunLoop` isn't annotated `Sendable`, but the only calls made on it from other
        // threads, `CFRunLoopPerformBlock` and `CFRunLoopWakeUp`, are documented as thread-safe.
        // `source` is itself `Sendable` (a lock-guarded thunk).
        private let source: Memo<CFRunLoop>

        /// Creates an executor on a run loop. The caller keeps the run loop running.
        ///
        /// - Parameter runLoop: The run loop jobs run on.
        public init(_ runLoop: CFRunLoop) {
            let fixed = FixedRunLoop(runLoop)
            source = Memo { fixed.runLoop }
        }

        private init(starting: @escaping @Sendable () -> CFRunLoop) {
            source = Memo(starting)
        }

        /// The run loop jobs run on, for scheduling Foundation objects on it. Reading it starts a
        /// ``thread(name:)`` executor's thread, if the first job hasn't already.
        public var runLoop: CFRunLoop {
            source.value
        }

        /// Whether the run loop exists yet: always `true`, except for a ``thread(name:)`` executor that
        /// hasn't run a job.
        var isStarted: Bool {
            source.isEvaluated
        }

        /// The main run loop.
        public static let main = RunLoopExecutor(CFRunLoopGetMain())

        /// An executor on a dedicated thread that runs its run loop for the rest of the process.
        ///
        /// Calling this only describes the thread: it starts with the first job (or the first read of
        /// ``runLoop``), so a world can be built without side effects. Keep the executor for as long as
        /// you need the place; each call describes a new thread.
        ///
        /// - Parameter name: The thread's name, for debuggers and crash logs.
        public static func thread(name: String = "Hourglass.RunLoop") -> RunLoopExecutor {
            RunLoopExecutor { startRunLoopThread(name: name) }
        }

        public func enqueue(_ job: consuming ExecutorJob) {
            let job = UnownedJob(job)
            let executor = asUnownedSerialExecutor()
            let runLoop = runLoop
            CFRunLoopPerformBlock(runLoop, CFRunLoopMode.commonModes.rawValue) {
                job.runSynchronously(on: executor)
            }
            CFRunLoopWakeUp(runLoop)
        }
    }

    /// Starts a thread that runs its run loop forever and returns that run loop once it exists.
    private func startRunLoopThread(name: String) -> CFRunLoop {
        let handoff = RunLoopHandoff()
        let thread = Thread {
            handoff.runLoop = CFRunLoopGetCurrent()
            // A timer that never fires keeps the run loop from returning while it has no work.
            let keepAlive = CFRunLoopTimerCreateWithHandler(nil, .greatestFiniteMagnitude, 0, 0, 0) { _ in }
            CFRunLoopAddTimer(CFRunLoopGetCurrent(), keepAlive, .defaultMode)
            handoff.ready.signal()
            CFRunLoopRun()
        }
        thread.name = name
        thread.start()
        handoff.ready.wait()
        return handoff.runLoop ?? CFRunLoopGetMain()
    }

    /// A run loop that's already running, carried into the memo's thunk.
    private struct FixedRunLoop: @unchecked Sendable {
        // @unchecked: the run loop is only passed to `CFRunLoopPerformBlock` and `CFRunLoopWakeUp`,
        // which are documented as thread-safe.
        let runLoop: CFRunLoop

        init(_ runLoop: CFRunLoop) {
            self.runLoop = runLoop
        }
    }

    /// Hands the new thread's run loop to the thread that started it.
    private final class RunLoopHandoff: @unchecked Sendable {
        // @unchecked: `runLoop` is written once on the new thread before `ready.signal()` and read only
        // after `ready.wait()`; the semaphore orders the two.
        var runLoop: CFRunLoop?
        let ready = DispatchSemaphore(value: 0)
    }
#endif
