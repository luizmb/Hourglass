// SPDX-License-Identifier: Apache-2.0

import Dispatch
import Foundation
@testable import Hourglass
import Testing

// Runs `body` isolated to `place`: the hop every test below makes.
private func perform<Place: Actor, T: Sendable>(on place: isolated Place, _ body: @Sendable () -> T) -> T {
    body()
}

// MARK: - JobQueue (pure)

@Suite struct JobQueueTests {
    @Test func pushMakesTheCallerTheDrainerOnlyWhenIdle() {
        var queue = JobQueue<Int>()
        let outcomes = [queue.push(1), queue.push(2)]
        let drained = [queue.handOff(), queue.handOff(), queue.handOff()]
        let stoppedRunning = !queue.isRunning
        let drainsAgain = queue.push(3)
        #expect(outcomes == [true, false])
        #expect(drained == [1, 2, nil])
        #expect(stoppedRunning)
        #expect(drainsAgain)
    }

    @Test func jobsPushedWhileDrainingRunAfterTheCurrentOneInOrder() {
        var queue = JobQueue<Int>()
        var ran: [Int] = []
        _ = queue.push(1)
        while let job = queue.handOff() {
            ran.append(job)
            if job == 1 {
                let becameDrainer = [queue.push(2), queue.push(3)]
                #expect(becameDrainer == [false, false])
            }
        }
        #expect(ran == [1, 2, 3])
    }

    @Test func claimIsExclusiveUntilReleased() {
        var queue = JobQueue<Int>()
        queue.enqueue(1)
        queue.enqueue(2)
        let first = [queue.claim(), queue.claim()]
        queue.release()
        let second = queue.claim()
        queue.release()
        let empty = queue.claim()
        #expect(first == [1, nil])
        #expect(second == 2)
        #expect(empty == nil)
    }
}

// MARK: - Executors

@Suite(.timeLimit(.minutes(1))) struct ExecutorTests {
    @Test func immediateRunsIsolatedWorkAndReturnsItsValue() async {
        guard #available(macOS 14, iOS 17, tvOS 17, watchOS 10, visionOS 1, *) else { return }
        let place = ImmediateActor.immediate
        let value = await perform(on: place) {
            place.assertIsolated()
            return 42
        }
        #expect(value == 42)
    }

    @Test func testExecutorHoldsJobsUntilDrainedThenRunsThemInOrder() async {
        guard #available(macOS 14, iOS 17, tvOS 17, watchOS 10, visionOS 1, *) else { return }
        let place = TestActor()
        let log = Collector<Int>()
        let first = Task { await perform(on: place) { log.append(1) } }
        await place.executor.waitForJobs(count: 1)
        let second = Task { await perform(on: place) { log.append(2) } }
        await place.executor.waitForJobs(count: 2)

        #expect(log.values.isEmpty)
        #expect(place.executor.pendingCount == 2)
        #expect(place.executor.runNext())
        #expect(log.values == [1])
        #expect(place.executor.runAll() == 1)
        #expect(log.values == [1, 2])
        #expect(!place.executor.runNext())

        await first.value
        await second.value
    }

    @Test func testExecutorRunsJobsIsolatedToItsPlace() async {
        guard #available(macOS 14, iOS 17, tvOS 17, watchOS 10, visionOS 1, *) else { return }
        let place = TestActor()
        let task = Task { await perform(on: place) { place.assertIsolated() } }
        await place.executor.waitForJobs()
        place.executor.runAll()
        await task.value
    }

    @Test func runUntilIdleFollowsAFlowThatHopsBackSeveralTimes() async {
        guard #available(macOS 14, iOS 17, tvOS 17, watchOS 10, visionOS 1, *) else { return }
        let place = TestActor()
        let elsewhere = ImmediateActor.immediate
        let log = Collector<Int>()
        let task = Task {
            await perform(on: place) { log.append(1) }
            await perform(on: elsewhere) { log.append(2) }
            await perform(on: place) { log.append(3) }
        }
        await place.executor.waitForJobs()
        await place.executor.runUntilIdle()
        await task.value
        #expect(log.values == [1, 2, 3])
    }

    @Test func unimplementedReportsAndStillRuns() async {
        guard #available(macOS 14, iOS 17, tvOS 17, watchOS 10, visionOS 1, *) else { return }
        let reports = Collector<String>()
        let place = UnimplementedActor.unimplemented("must not hop") { reports.append($0) }
        let value = await perform(on: place) { 7 }
        #expect(value == 7)
        #expect(!reports.values.isEmpty)
        #expect(reports.values.allSatisfy { $0.contains("must not hop") })
    }

    @Test func dispatchQueueRunsJobsOnItsQueue() async {
        guard #available(macOS 14, iOS 17, tvOS 17, watchOS 10, visionOS 1, *) else { return }
        let place = DispatchQueueActor.queue(label: "hourglass.tests")
        let queue = place.executor.queue
        let value = await perform(on: place) {
            dispatchPrecondition(condition: .onQueue(queue))
            place.assertIsolated()
            return 5
        }
        #expect(value == 5)
    }

    @Test func placesAreActors() {
        guard #available(macOS 14, iOS 17, tvOS 17, watchOS 10, visionOS 1, *) else { return }
        let places: [any Actor] = [ImmediateActor.immediate, TestActor(), DispatchQueueActor.queue(label: "erased")]
        #expect(places.count == 3)
    }

    #if canImport(Darwin)
        @Test func runLoopThreadStartsOnFirstJobAndRunsJobsOnItsRunLoop() async {
            guard #available(macOS 14, iOS 17, tvOS 17, watchOS 10, visionOS 1, *) else { return }
            let executor = RunLoopExecutor.thread(name: "hourglass.tests.runloop")
            #expect(!executor.isStarted)

            let place = RunLoopActor(executor: executor)
            let (name, onItsRunLoop) = await perform(on: place) {
                (Thread.current.name, CFRunLoopGetCurrent() === executor.runLoop)
            }
            #expect(executor.isStarted)
            #expect(name == "hourglass.tests.runloop")
            #expect(onItsRunLoop)
        }
    #endif
}
