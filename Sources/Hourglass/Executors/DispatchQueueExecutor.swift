// SPDX-License-Identifier: Apache-2.0

import Dispatch

/// A serial executor that runs jobs on a serial `DispatchQueue`.
///
/// Available on every platform Hourglass supports (Dispatch ships with Swift on Linux, Windows and
/// Android). Use it as the *where* for code that must share a queue with Dispatch-only APIs, such as
/// a `DispatchSourceRead`: isolate the code to a ``DispatchQueueActor`` and hand the API
/// ``queue``.
///
/// The executor creates its queue, so the queue is always serial. Creating it is cheap and starts
/// no thread: Dispatch only brings a thread in when work is submitted.
@available(macOS 14, iOS 17, tvOS 17, watchOS 10, visionOS 1, *)
public final class DispatchQueueExecutor: SerialExecutor, Sendable {
    /// The serial queue jobs run on, for Dispatch APIs that need one.
    public let queue: DispatchQueue

    private init(serial queue: DispatchQueue) {
        self.queue = queue
    }

    /// Creates an executor on a new serial queue.
    ///
    /// - Parameters:
    ///   - label: The queue's label, for debuggers and crash logs.
    ///   - qos: The queue's quality of service.
    ///   - target: A queue to target, if any. The new queue stays serial whatever it targets.
    public convenience init(label: String, qos: DispatchQoS = .unspecified, target: DispatchQueue? = nil) {
        self.init(serial: DispatchQueue(label: label, qos: qos, target: target))
    }

    /// The main dispatch queue. Something must drain it: an app's main run loop, or `dispatchMain()`.
    public static let main = DispatchQueueExecutor(serial: .main)

    public func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        let executor = asUnownedSerialExecutor()
        queue.async { job.runSynchronously(on: executor) }
    }
}
