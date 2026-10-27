// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

#if os(iOS)
import Foundation
import os

/// The thread all engine calls run on: sdkjs is bound to one thread and needs a 16 MB stack,
/// and GCD guarantees neither. Its run loop runs the blocks in order, and the idle jobs
/// (`whenIdle`) only when no block is waiting.
final class EngineThread: Thread {

    static let shared: EngineThread = {
        let thread = EngineThread()
        thread.name = "eu.eurooffice.engine"
        thread.stackSize = 16 << 20
        thread.start()
        thread.started.wait()
        return thread
    }()

    private let started = DispatchSemaphore(value: 0)
    private var runLoop: CFRunLoop!
    private let idleJobs = OSAllocatedUnfairLock(initialState: [() -> Void]())

    override func main() {
        runLoop = CFRunLoopGetCurrent()
        // A port keeps the run loop running while there is nothing to do
        RunLoop.current.add(Port(), forMode: .default)
        // Before the run loop sleeps, nothing else is queued: run one idle job, then look again
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 0) { [unowned self] _, _ in
            guard let job = idleJobs.withLock({ $0.isEmpty ? nil : $0.removeFirst() }) else { return }
            job()
            CFRunLoopWakeUp(runLoop)
        }
        CFRunLoopAddObserver(runLoop, observer, .defaultMode)
        started.signal()
        while true { RunLoop.current.run() }
    }

    func async(_ block: @escaping () -> Void) {
        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.defaultMode.rawValue, block)
        CFRunLoopWakeUp(runLoop)
    }

    /// Replaces the idle jobs, which run in order while nothing else is queued: work that can wait or be dropped.
    func whenIdle(_ jobs: [() -> Void]) {
        idleJobs.withLock { $0 = jobs }
        CFRunLoopWakeUp(runLoop)
    }

    /// Waits for the result; never call it from the main thread while the engine may wait for it.
    func sync<T>(_ block: @escaping () -> T) -> T {
        if Thread.current == self { return block() }
        var result: T?
        let done = DispatchSemaphore(value: 0)
        async {
            result = block()
            done.signal()
        }
        done.wait()
        return result!
    }
}
#endif
