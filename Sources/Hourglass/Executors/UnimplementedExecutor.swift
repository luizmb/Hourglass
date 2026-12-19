// SPDX-License-Identifier: Apache-2.0

/// A serial executor that reports a failure whenever a job is enqueued on it.
///
/// The executor counterpart of ``UnimplementedClock``: inject it where a code path must *not* hop
/// to some place (the main run loop, a socket queue), and the reporter fires if it does.
///
/// To stay dependency-free and portable, it imports no test framework; wire the reporter at the
/// call site:
///
/// ```swift
/// import Testing
///
/// let place = UnimplementedActor.unimplemented("cache hit must not touch the network queue") {
///     Issue.record(Comment(rawValue: $0))
/// }
/// ```
///
/// After reporting, the job still runs, inline and serially as on an ``ImmediateExecutor``, so the
/// stray hop surfaces as a recorded issue instead of a test that hangs.
@available(macOS 14, iOS 17, tvOS 17, watchOS 10, visionOS 1, *)
public final class UnimplementedExecutor: SerialExecutor, Sendable {
    private let label: String
    private let fileID: StaticString
    private let line: UInt
    private let onUse: @Sendable (String) -> Void
    private let trampoline = Trampoline()

    /// Creates an unimplemented executor.
    ///
    /// - Parameters:
    ///   - label: A short description of the expectation, included in the failure message.
    ///   - fileID: Source location captured for the message. Leave as the default.
    ///   - line: Source location captured for the message. Leave as the default.
    ///   - onUse: Invoked with a describing message for every job enqueued. Wire it to your test
    ///     framework (e.g. `Issue.record`).
    public init(
        _ label: String = "",
        fileID: StaticString = #fileID,
        line: UInt = #line,
        onUse: @escaping @Sendable (String) -> Void
    ) {
        self.label = label
        self.fileID = fileID
        self.line = line
        self.onUse = onUse
    }

    public func enqueue(_ job: consuming ExecutorJob) {
        onUse("UnimplementedExecutor was used at \(fileID):\(line)\(label.isEmpty ? "" : " — \(label)")")
        trampoline.enqueue(UnownedJob(job), on: asUnownedSerialExecutor())
    }
}
