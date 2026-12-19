// SPDX-License-Identifier: Apache-2.0

import Foundation

/// A mutable cell that applies state transitions one at a time.
///
/// The transitions are `(inout State) -> Output`, Swift's form of the State monad's `s -> (s, a)`
/// (the same shape as a reducer), so the logic stays in pure `mutating` functions on `State` and
/// the cell only contributes mutual exclusion.
///
/// `@unchecked Sendable`: `state` is read and written only inside `lock`.
final class Locked<State>: @unchecked Sendable {
    private let lock = NSLock()
    private var state: State

    init(_ state: State) {
        self.state = state
    }

    func withLock<Output>(_ transition: (inout State) -> Output) -> Output {
        lock.withLock { transition(&state) }
    }
}

/// A thunk evaluated at most once, on first use: a value whose construction is an effect (starting
/// a thread, say) can then be described up front and pay for that effect only when it's needed.
final class Memo<Value>: @unchecked Sendable {
    // @unchecked: `make` is `@Sendable`; the cached value is read and written only inside `cell`.
    private let cell = Locked<Value?>(nil)
    private let make: @Sendable () -> Value

    init(_ make: @escaping @Sendable () -> Value) {
        self.make = make
    }

    var value: Value {
        cell.withLock { cached in
            let value = cached ?? make()
            cached = value
            return value
        }
    }

    var isEvaluated: Bool {
        cell.withLock { $0 != nil }
    }
}
