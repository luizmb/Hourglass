# Choosing an Executor

Pick *where* code runs, in production and in tests.

## Overview

Combine's `Scheduler` mixed two concerns that Swift Concurrency splits apart:

- **When**: now, sleep, deadlines. That's a `Clock`, the first half of Hourglass.
- **Where**: thread, queue, run loop. That's the serial executor behind an actor.

Hourglass treats *where* like *when*: as an injected value. A place is an ``ExecutorActor``, an
actor whose isolation is a given `SerialExecutor`. Code isolated to it runs wherever that executor
runs jobs. The logic only receives the place; which place it gets, a run loop, a queue, or a test
executor that holds every job, is decided once, at the application's boundary.

The golden rule is the same as for clocks: **never reach for a place ambiently.** Don't hard-code
`DispatchQueue.main`, `RunLoop.current` or a global actor deep inside your logic. Take the place as
a parameter, and let the world decide.

```swift
struct ResolverWorld: Sendable {
    let place: RunLoopActor
}

extension ResolverWorld {
    static let app = ResolverWorld(place: .main)                     // apps run the main run loop
    static let cli = ResolverWorld(place: .thread(name: "resolver")) // CLIs don't
}

// The logic: isolated to whatever place it's given.
func startResolve(_ service: NetService, on place: isolated RunLoopActor) {
    service.schedule(in: .current, forMode: .default)   // `.current` is the place's run loop
    service.resolve(withTimeout: 5)
}
```

Executors need macOS 14, iOS 17, tvOS 17, watchOS 10 or visionOS 1 on Apple platforms (custom
executors arrived with them); the clocks don't.

## Production places

### `RunLoopActor`

For APIs that report only on the run loop they are scheduled on, such as `NetService`. Swift
Concurrency threads never run their run loop, and neither does a command-line tool's async `main`,
so such code must be isolated to a run loop that runs.

- `RunLoopActor.main`: the main run loop. Apps run it.
- `RunLoopActor.thread(name:)`: a dedicated thread that runs its run loop, for command-line tools
  and servers. Calling it only *describes* the thread: it starts with the first job, so building
  the world has no side effect.

Apple platforms only.

### `DispatchQueueActor`

For code that shares a serial queue with Dispatch-only APIs, such as a `DispatchSourceRead`. Isolate
the code to the place, and hand the API ``DispatchQueueExecutor/queue``: both then run on the same
serial queue.

```swift
let place = DispatchQueueActor.queue(label: "udp")
let source = DispatchSource.makeReadSource(fileDescriptor: socket, queue: place.executor.queue)
```

The executor creates the queue itself, so the queue is always serial. Available on every platform.

### `MainActor` and your own actors

`MainActor.shared` is a place too. Anything that takes `any Actor`, such as ReactiveConcurrency's
`subscribe(on:)` and `receive(on:)`, accepts every place in this article.

## Test places

### `TestActor`: control where and when

A ``TestExecutor`` holds every job until the test runs it, so the order in which isolated work
happens is decided by the test, not by the scheduler.

- ``TestExecutor/waitForJobs(count:)``: wait until work started elsewhere has hopped here.
- ``TestExecutor/runNext()``: run the oldest job.
- ``TestExecutor/runAll()``: run jobs until none is left, including jobs enqueued meanwhile.
- ``TestExecutor/runUntilIdle()``: keep draining a flow that hops here several times.

```swift
let place = TestActor()
let task = Task { await startResolve(service, on: place) }

await place.executor.waitForJobs()
#expect(place.executor.pendingCount == 1)   // enqueued, not run
place.executor.runAll()                     // runs now, on the test's thread
await task.value
```

### `ImmediateActor`: run at once

An ``ImmediateExecutor`` runs each job inline, on the thread that enqueues it. Use it in fast tests
that care about *what* the code does, not *where*.

### `UnimplementedActor`: prove a path never hops

An ``UnimplementedExecutor`` reports through an injected closure whenever work hops to it, then runs
the work anyway, so a stray hop is a recorded issue, not a hang.

```swift
let place = UnimplementedActor.unimplemented("cache hit must not resolve") {
    Issue.record(Comment(rawValue: $0))
}
```

## Laws

Every executor here is serial: one job at a time, in the order jobs were enqueued. A job enqueued
while another is running (from another thread, or from inside the running job) waits its turn
instead of running on top of it. The ``ImmediateExecutor``, ``TestExecutor`` and
``UnimplementedExecutor`` share one implementation of these rules, as a pure value tested without
any concurrency.

## Hiding the place

Store a place as `any Actor` to hide which one it is. Store the concrete alias (``RunLoopActor``,
``DispatchQueueActor``) when the code needs what only that executor has: a run loop to schedule a
`NetService` on, a queue for a `DispatchSource`.
