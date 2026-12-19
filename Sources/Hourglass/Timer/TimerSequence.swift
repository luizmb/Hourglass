// SPDX-License-Identifier: Apache-2.0

/// When a timer emits its first tick.
public enum FirstTick: Sendable, Hashable {
    /// The first tick fires after one full interval (the default).
    case afterInterval
    /// The first tick fires at once, carrying the clock's `now` read when the timer starts; the
    /// following ticks keep the interval's cadence from that instant.
    case immediately
}

/// Returns an `AsyncStream` that emits the current clock instant at every `interval`.
/// The first tick fires after one full `interval` from the call site.
/// The stream runs until cancelled.
public func timerSequence<C: Clock>(every interval: C.Instant.Duration, clock: C) -> AsyncStream<C.Instant>
where C: Sendable {
    timerSequence(every: interval, clock: clock, firstTick: .afterInterval)
}

/// Returns an `AsyncStream` that emits the current clock instant at every `interval`, with the
/// first tick either at once or after one interval.
///
/// With ``FirstTick/immediately`` the stream starts with `clock.now`, read when the timer starts
/// (when the stream is created, as every tick's schedule is), then ticks every `interval` from that
/// instant: "now, then every interval" in one call. The stream runs until cancelled.
/// - Parameters:
///   - interval: The time between ticks.
///   - clock: The clock that measures the interval and supplies each tick's instant.
///   - firstTick: When the first tick fires.
public func timerSequence<C: Clock>(
    every interval: C.Instant.Duration,
    clock: C,
    firstTick: FirstTick
) -> AsyncStream<C.Instant>
where C: Sendable {
    AsyncStream { continuation in
        let task = Task {
            let start = clock.now
            if firstTick == .immediately, case .terminated = continuation.yield(start) { return }
            var next = start.advanced(by: interval)
            while !Task.isCancelled {
                try? await clock.sleep(until: next, tolerance: nil)
                guard !Task.isCancelled else { return }
                if case .terminated = continuation.yield(clock.now) { return }
                next = next.advanced(by: interval)
                // Cooperative yield: with a clock whose `sleep` returns without suspending (e.g.
                // ``ImmediateClock``) this loop would otherwise monopolise the executor and starve
                // the consumer on a single-threaded runtime. This hands the thread back each tick.
                await Task.yield()
            }
        }
        continuation.onTermination = { _ in task.cancel() }
    }
}

public extension Clock where Self: Sendable {
    /// Returns an `AsyncStream` that emits this clock's current instant at every `interval`.
    /// The first tick fires after one full `interval` unless `firstTick` is
    /// ``FirstTick/immediately``; the stream runs until cancelled.
    ///
    /// A method-style spelling of ``timerSequence(every:clock:firstTick:)`` —
    /// `clock.timer(every: .seconds(1))`.
    func timer(every interval: Instant.Duration, firstTick: FirstTick = .afterInterval) -> AsyncStream<Instant> {
        timerSequence(every: interval, clock: self, firstTick: firstTick)
    }
}
