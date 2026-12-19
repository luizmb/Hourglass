// SPDX-License-Identifier: Apache-2.0

import Dispatch

// SwiftLint's `modifier_order` wants `nonisolated public`; SwiftFormat's `modifierOrder` the reverse.
// swiftformat:disable modifierOrder

/// A *place* where code runs: an actor whose isolation is a given serial executor.
///
/// Swift Concurrency splits Combine's `Scheduler` in two. *When* is a `Clock`; *where* is the
/// executor behind an actor. `ExecutorActor` turns any `SerialExecutor` into such a place, so code
/// isolated to it (through an `isolated` parameter, or ReactiveConcurrency's `subscribe(on:)` /
/// `receive(on:)`, which take `any Actor`) runs wherever that executor runs jobs.
///
/// As with clocks, the effectful choice is made once, at the application's boundary (the world),
/// and everything below only receives the place:
///
/// | Place | Executor | Use it when |
/// |---|---|---|
/// | ``RunLoopActor`` `.main` / `.thread(name:)` | ``RunLoopExecutor`` | An API reports only on a running run loop (`NetService`) |
/// | ``DispatchQueueActor`` `.queue(label:)` | ``DispatchQueueExecutor`` | Code shares a serial queue with Dispatch APIs |
/// | ``TestActor`` | ``TestExecutor`` | Tests decide when and in what order isolated work runs |
/// | ``ImmediateActor`` `.immediate` | ``ImmediateExecutor`` | Fast tests that don't care where work runs |
/// | ``UnimplementedActor`` `.unimplemented` | ``UnimplementedExecutor`` | Asserting a path never hops there |
///
/// To hide which place it is, store it as `any Actor`; to keep executor-specific capabilities
/// (a run loop for `NetService`, a queue for `DispatchSourceRead`), store the concrete alias.
///
/// Two actors over the same executor are the same place: their code never runs concurrently.
@available(macOS 14, iOS 17, tvOS 17, watchOS 10, visionOS 1, *)
public actor ExecutorActor<Executor: SerialExecutor> {
    /// The executor this place runs its code on.
    nonisolated public let executor: Executor

    /// Creates a place isolated to `executor`.
    ///
    /// - Parameter executor: The serial executor code isolated to this actor runs on.
    public init(executor: Executor) {
        self.executor = executor
    }

    nonisolated public var unownedExecutor: UnownedSerialExecutor {
        executor.asUnownedSerialExecutor()
    }
}

// swiftformat:enable modifierOrder

// MARK: - The menu

/// A place on a serial dispatch queue. See ``DispatchQueueExecutor``.
@available(macOS 14, iOS 17, tvOS 17, watchOS 10, visionOS 1, *)
public typealias DispatchQueueActor = ExecutorActor<DispatchQueueExecutor>

/// A place where tests decide when isolated work runs. See ``TestExecutor``.
@available(macOS 14, iOS 17, tvOS 17, watchOS 10, visionOS 1, *)
public typealias TestActor = ExecutorActor<TestExecutor>

/// A place where isolated work runs at once, inline. See ``ImmediateExecutor``.
@available(macOS 14, iOS 17, tvOS 17, watchOS 10, visionOS 1, *)
public typealias ImmediateActor = ExecutorActor<ImmediateExecutor>

/// A place that reports any use. See ``UnimplementedExecutor``.
@available(macOS 14, iOS 17, tvOS 17, watchOS 10, visionOS 1, *)
public typealias UnimplementedActor = ExecutorActor<UnimplementedExecutor>

@available(macOS 14, iOS 17, tvOS 17, watchOS 10, visionOS 1, *)
public extension ExecutorActor where Executor == DispatchQueueExecutor {
    /// A place on a new serial dispatch queue.
    ///
    /// - Parameters:
    ///   - label: The queue's label, for debuggers and crash logs.
    ///   - qos: The queue's quality of service.
    ///   - target: A queue to target, if any.
    static func queue(label: String, qos: DispatchQoS = .unspecified, target: DispatchQueue? = nil) -> DispatchQueueActor {
        DispatchQueueActor(executor: DispatchQueueExecutor(label: label, qos: qos, target: target))
    }

    /// A place on the main dispatch queue.
    static var mainQueue: DispatchQueueActor {
        DispatchQueueActor(executor: .main)
    }
}

@available(macOS 14, iOS 17, tvOS 17, watchOS 10, visionOS 1, *)
public extension ExecutorActor where Executor == TestExecutor {
    /// A place on a new ``TestExecutor``; drive it through ``executor``.
    init() {
        self.init(executor: TestExecutor())
    }
}

@available(macOS 14, iOS 17, tvOS 17, watchOS 10, visionOS 1, *)
public extension ExecutorActor where Executor == ImmediateExecutor {
    /// A place on a new ``ImmediateExecutor``.
    static var immediate: ImmediateActor {
        ImmediateActor(executor: ImmediateExecutor())
    }
}

@available(macOS 14, iOS 17, tvOS 17, watchOS 10, visionOS 1, *)
public extension ExecutorActor where Executor == UnimplementedExecutor {
    /// A place on a new ``UnimplementedExecutor``.
    ///
    /// - Parameters:
    ///   - label: A short description of the expectation, included in the failure message.
    ///   - fileID: Source location captured for the message. Leave as the default.
    ///   - line: Source location captured for the message. Leave as the default.
    ///   - onUse: Invoked with a describing message for every hop to this place.
    static func unimplemented(
        _ label: String = "",
        fileID: StaticString = #fileID,
        line: UInt = #line,
        onUse: @escaping @Sendable (String) -> Void
    ) -> UnimplementedActor {
        UnimplementedActor(executor: UnimplementedExecutor(label, fileID: fileID, line: line, onUse: onUse))
    }
}

#if canImport(Darwin)
    /// A place on a run loop that is running. See ``RunLoopExecutor``.
    @available(macOS 14, iOS 17, tvOS 17, watchOS 10, visionOS 1, *)
    public typealias RunLoopActor = ExecutorActor<RunLoopExecutor>

    @available(macOS 14, iOS 17, tvOS 17, watchOS 10, visionOS 1, *)
    public extension ExecutorActor where Executor == RunLoopExecutor {
        /// A place on the main run loop.
        static var main: RunLoopActor {
            RunLoopActor(executor: .main)
        }

        /// A place on a dedicated thread running its run loop. The thread starts with the first hop.
        ///
        /// - Parameter name: The thread's name, for debuggers and crash logs.
        static func thread(name: String = "Hourglass.RunLoop") -> RunLoopActor {
            RunLoopActor(executor: .thread(name: name))
        }
    }
#endif
