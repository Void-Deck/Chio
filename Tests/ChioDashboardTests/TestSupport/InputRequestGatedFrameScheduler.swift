import Foundation
import SwiftTUIRuntime

/// Keeps scheduled work queued while the input pump delivers a batch across turns.
final class InputRequestGatedFrameScheduler {
    private let scheduler = FrameScheduler()
    private let lock = NSLock()
    private var remainingInputRequests = 0

    private var canRender: Bool { lock.withLock { remainingInputRequests == 0 } }

    func holdFrames(untilInputRequestCount count: Int) {
        lock.withLock { remainingInputRequests = count }
    }
}

extension InputRequestGatedFrameScheduler: FrameScheduling {
    func requestInput() {
        scheduler.requestInput()
        // The final accessibility acknowledgement requests input during dispatch.
        // The run loop acquires frames only after that dispatch returns.
        lock.withLock {
            if remainingInputRequests > 0 { remainingInputRequests -= 1 }
        }
    }

    func hasPendingFrame(at now: MonotonicInstant) -> Bool {
        canRender && scheduler.hasPendingFrame(at: now)
    }

    func nextWakeInstant(after now: MonotonicInstant) -> MonotonicInstant? {
        canRender ? scheduler.nextWakeInstant(after: now) : nil
    }

    func consumeReadyFrame(at now: MonotonicInstant) -> ScheduledFrame? {
        canRender ? scheduler.consumeReadyFrame(at: now) : nil
    }

    func consumeReadyFrame(at now: MonotonicInstant, armedBefore cut: DeadlineArmCut) -> ScheduledFrame? {
        canRender ? scheduler.consumeReadyFrame(at: now, armedBefore: cut) : nil
    }

    var deadlineArmCut: DeadlineArmCut { scheduler.deadlineArmCut }
    func requestInvalidation(of identities: Set<Identity>) { scheduler.requestInvalidation(of: identities) }
    func requestSignal(named name: String) { scheduler.requestSignal(named: name) }
    func requestSignal(_ signal: RuntimeSignal) { scheduler.requestSignal(signal) }
    func requestExternalWake(reason: String) { scheduler.requestExternalWake(reason: reason) }
    func requestDeadline(_ deadline: MonotonicInstant) { scheduler.requestDeadline(deadline) }
    func reset() { scheduler.reset() }
}
