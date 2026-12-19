// SPDX-License-Identifier: Apache-2.0

/// A type-erased `Clock` that hides the concrete clock and its `Instant` type, keeping only the
/// `Duration` visible.
///
/// `Clock` has *two* associated types — `Instant` and `Duration` — and `Instant` is itself
/// constrained to `InstantProtocol`. That makes `any Clock` nearly useless: it erases `Duration`,
/// so you can't `sleep(for: .seconds(1))` or compare two instants' separation in a concrete unit.
///
/// `AnyClock` resolves this the way `AnySchedulerOf` does for Combine schedulers: it fixes
/// `Duration` as the single generic parameter and supplies its **own** canonical `Instant` —
/// a `Duration`-offset from the moment the wrapped clock was erased. Any conforming clock whose
/// `Duration` matches can be erased into it, regardless of its native `Instant`:
///
/// ```swift
/// let live: AnyClock<Duration> = ContinuousClock().eraseToAnyClock()
/// let test: AnyClock<Duration> = TestClock().eraseToAnyClock()   // same type — swappable
/// try await live.sleep(for: .milliseconds(300))
/// ```
///
/// Because `ContinuousClock`, `TestClock`, and `ImmediateClock` each declare a *distinct* nested
/// `Instant`, you cannot unify them by fixing `Instant`; you can only fix `Duration`. `AnyClock`
/// measures every instant as an offset from an *origin*, an instant of the wrapped clock, and
/// translates to and from it, so `now`, `sleep`, and instant arithmetic all route back to the
/// wrapped clock faithfully.
///
/// ## Choosing the origin
///
/// ``init(_:origin:)`` (and `Clock.eraseToAnyClock(origin:)`) take the origin explicitly, so
/// erasing is pure: it stores the clock and reads nothing. Erasures that share an origin produce
/// comparable instants. ``init(_:)`` is the boundary convenience: it reads `base.now` once, when
/// called, and uses that as the origin. Reading the clock is an effect, so prefer the explicit form
/// anywhere but the application's boundary.
///
/// ```swift
/// let base = ContinuousClock()
/// let origin = base.now                                // read once, at the boundary
/// let a = base.eraseToAnyClock(origin: origin)         // pure: no read
/// let b = AnyClock(base, origin: origin)               // a.now and b.now are comparable
/// ```
public struct AnyClock<Duration: DurationProtocol & Hashable & Sendable>: Clock, Sendable {
    /// `AnyClock`'s canonical instant: a `Duration` offset measured from the erasure's origin.
    /// Monotonic whenever the underlying clock is.
    public struct Instant: InstantProtocol, Sendable, Hashable {
        /// Offset from the erasure origin. Two `AnyClock` instants are only comparable when they
        /// come from erasures of the same clock with the same origin.
        public var offset: Duration

        public init(offset: Duration) { self.offset = offset }

        public func advanced(by duration: Duration) -> Self { .init(offset: offset + duration) }
        public func duration(to other: Self) -> Duration { other.offset - offset }
        public static func < (lhs: Self, rhs: Self) -> Bool { lhs.offset < rhs.offset }
    }

    private let _now: @Sendable () -> Instant
    private let _minimumResolution: @Sendable () -> Duration
    private let _sleep: @Sendable (Instant, Duration?) async throws -> Void

    /// Erases `base`, measuring instants from `origin`. Pure: it stores the clock and doesn't read it.
    ///
    /// Erasures of the same clock with the same origin produce comparable instants.
    ///
    /// - Parameters:
    ///   - base: Any `Sendable` clock whose `Duration` matches this `AnyClock`'s.
    ///   - origin: The instant of `base` that is offset zero.
    public init<Base: Clock & Sendable>(_ base: Base, origin: Base.Instant) where Base.Duration == Duration {
        _now = { Instant(offset: origin.duration(to: base.now)) }
        _minimumResolution = { base.minimumResolution }
        _sleep = { deadline, tolerance in
            try await base.sleep(until: origin.advanced(by: deadline.offset), tolerance: tolerance)
        }
    }

    /// Erases `base`, reading `base.now` once, now, as the offset origin.
    ///
    /// Reading the clock is an effect: this is a convenience for the application's boundary. Where
    /// erasure should be pure (a world's initializer, a test that erases after advancing a
    /// `TestClock`), pass the origin with ``init(_:origin:)``.
    ///
    /// - Parameter base: Any `Sendable` clock whose `Duration` matches this `AnyClock`'s.
    public init<Base: Clock & Sendable>(_ base: Base) where Base.Duration == Duration {
        self.init(base, origin: base.now)
    }

    public var now: Instant { _now() }
    public var minimumResolution: Duration { _minimumResolution() }

    public func sleep(until deadline: Instant, tolerance: Duration?) async throws {
        try await _sleep(deadline, tolerance)
    }
}

public extension Clock where Self: Sendable {
    /// Erases this clock into an ``AnyClock`` keyed on its `Duration`.
    ///
    /// Lets call sites store or pass a concrete clock without leaking its type — swap a live
    /// `ContinuousClock` for a `TestClock`/`ImmediateClock` of the same `Duration` behind one type.
    ///
    /// Reads `now` once, as the origin: see ``AnyClock/init(_:)``. For a pure erasure, use
    /// `eraseToAnyClock(origin:)`.
    func eraseToAnyClock() -> AnyClock<Duration> where Duration: Hashable { AnyClock(self) }

    /// Erases this clock into an ``AnyClock`` whose instants are offsets from `origin`.
    ///
    /// Pure: it doesn't read the clock. See ``AnyClock/init(_:origin:)``.
    /// - Parameter origin: The instant of this clock that is offset zero.
    func eraseToAnyClock(origin: Instant) -> AnyClock<Duration> where Duration: Hashable {
        AnyClock(self, origin: origin)
    }
}
