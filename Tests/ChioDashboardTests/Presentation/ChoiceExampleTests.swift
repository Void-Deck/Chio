@testable import ChioDashboard
import Foundation
import SwiftTUIRuntime
import Testing

@MainActor
@Suite(.serialized)
struct ChoiceExampleTests {
    @Test("Searchable single choice, hidden checks, validation, save and cancellation compose")
    func completeForm() async throws {
        try await withScheduledChoiceExample { input, scheduler, recorder in
            _ = try await recorder.wait(description: "language results ready") {
                $0.choiceContains("1 / 2") && $0.choiceResultsFocused
            }
            input.sendInput(Array("/rust\r\r".utf8))
            _ = try await recorder.wait(description: "Rust advances to capabilities and search") {
                $0.choiceContains("2 / 2") && $0.choiceEditorFocused
            }
            input.send(.key(.character("s"), modifiers: .ctrl))
            _ = try await recorder.wait(description: "empty selection rejected") {
                $0.choiceContains("Error: Choose at least 1")
            }
            try await checkChoice("build", label: "Build", recorder: recorder, sendInput: input.sendInput, send: input.send)
            input.send(.key(.escape))
            _ = try await recorder.wait(description: "all choices restored") { $0.choiceContains("6 of 6 items") }
            input.send(.key(.character("/")))
            _ = try await recorder.wait(description: "native search ready for second choice") { $0.choiceEditorFocused }
            try await checkChoice("test", label: "Test", recorder: recorder, sendInput: input.sendInput, send: input.send)
            let selected = try await recorder.wait(description: "hidden Build retained with Test") {
                $0.choiceContains("2 selected") && $0.choiceContains("1 hidden")
            }
            #expect(!selected.choiceContains("Error:"))
            input.send(.key(.character("s"), modifiers: .ctrl))
            _ = try await recorder.wait(description: "valid choices captured on Save") {
                $0.choiceContains("Saved: Rust · Build, Test")
            }
            input.send(.key(.space))
            _ = try await recorder.wait(description: "editing after Save clears success feedback") {
                $0.choiceContains("1 selected") && $0.choiceContains("unsaved choices") && !$0.choiceContains("Saved:")
            }
            input.send(.key(.character("b"), modifiers: .ctrl))
            let language = try await recorder.wait(description: "Back retains language query and selection") {
                $0.choiceContains("1 / 2") && $0.choiceQuery("rust") && $0.choiceContains("1 of 4 items")
                    && $0.choiceResultsFocused
            }
            let acknowledgement = AccessibilityActionRequest(target: "choice-language-batch", action: .focus, requestID: 1)
            let batch: [InputEvent] = [.key(.return), .key(.return), .accessibility(acknowledgement)]
            // A frame between Returns would route the second key to the capability editor.
            scheduler.holdFrames(untilInputCount: batch.count)
            input.send(batch)
            let returned = try await recorder.wait(
                after: language.sequence, description: "repeated old language activation cannot save capabilities"
            ) { frame in
                let response = frame.semantics.accessibilityActionResponse
                return response?.requestID == acknowledgement.requestID && response?.result == .staleTarget
                    && frame.choiceContains("2 / 2") && frame.choiceEditorFocused
            }
            #expect(returned.choiceContains("1 selected"))
            #expect(returned.choiceContains("unsaved choices"))
            #expect(!returned.choiceContains("Saved:"))
            input.send(.key(.character("b"), modifiers: .ctrl))
            _ = try await recorder.wait(description: "Back remains usable after repeated activation") {
                $0.choiceContains("1 / 2") && $0.choiceResultsFocused
            }
            input.send(.key(.character("x"), modifiers: .ctrl))
            _ = try await recorder.wait(description: "Cancel restores original language and clears query") {
                $0.choiceContains("Cancelled") && $0.choiceQuery("") && $0.choiceContains("4 of 4 items")
            }
            input.send(.key(.character("s"), modifiers: .ctrl))
            let cancelled = try await recorder.wait(description: "Cancel also restores original empty capabilities") {
                $0.choiceContains("2 / 2") && $0.choiceContains("0 selected")
            }
            #expect(!cancelled.choiceContains("Saved:"))
        }
    }

    @Test("Over-limit choices remain editable and unavailable choices cannot be saved")
    func validationBoundaries() async throws {
        try await withChoiceExample(
            draft: ChoiceDraft(capabilities: [.build, .test, .lint, .format]), step: .capabilities
        ) { session, _, recorder in
            _ = try await recorder.wait(description: "over-limit draft ready") {
                $0.choiceEditorFocused && $0.choiceContains("4 selected")
            }
            session.send(.key(.character("s"), modifiers: .ctrl))
            let invalid = try await recorder.wait(description: "maximum error without truncation") {
                $0.choiceContains("Error: Choose at most 3")
            }
            #expect(invalid.choiceContains("4 selected"))
            #expect(!invalid.choiceContains("Saved:"))
            session.sendInput(Array("format".utf8))
            _ = try await recorder.wait(description: "Format filter ready") { $0.choiceQuery("format") }
            session.send(.key(.return))
            _ = try await recorder.wait(description: "Format row ready to uncheck") { $0.choiceRowFocused("Format") }
            session.send(.key(.space))
            _ = try await recorder.wait(description: "user removes fourth choice") { $0.choiceContains("3 selected") }
            session.send(.key(.character("s"), modifiers: .ctrl))
            _ = try await recorder.wait(description: "corrected choices save") {
                $0.choiceContains("Saved: Swift · Build, Test, Lint")
            }
            session.send(.key(.space))
            _ = try await recorder.wait(description: "fourth choice can be checked again") { $0.choiceContains("4 selected") }
            session.send(.key(.character("s"), modifiers: .ctrl))
            let rejectedAfterSave = try await recorder.wait(description: "failed save replaces stale success feedback") {
                $0.choiceContains("Not saved") && $0.choiceContains("Error: Choose at most 3")
            }
            #expect(!rejectedAfterSave.choiceContains("Saved:"))
        }
        try await withChoiceExample(draft: ChoiceDraft(capabilities: [.deploy]), step: .capabilities) { session, _, recorder in
            _ = try await recorder.wait(description: "unavailable draft ready") { $0.choiceEditorFocused }
            session.send(.key(.character("s"), modifiers: .ctrl))
            let invalid = try await recorder.wait(description: "current availability checked on Save") {
                $0.choiceContains("Error: Unavailable: Deploy.")
            }
            #expect(!invalid.choiceContains("Saved:"))
            session.send(.key(.character("r"), modifiers: .ctrl))
            _ = try await recorder.wait(description: "explicit Reset removes unavailable choice") {
                $0.choiceContains("0 selected") && $0.choiceContains("Reset") && !$0.choiceContains("Error:")
            }
        }
    }

    @Test("Focused multi-choice editing survives theme and compact resize with visible actions")
    func compactInteraction() async throws {
        try await withChoiceExample(draft: ChoiceDraft(capabilities: [.build]), step: .capabilities) { session, surface, recorder in
            _ = try await recorder.wait(description: "capability editor ready") { $0.choiceEditorFocused }
            try await checkChoice("test", label: "Test", recorder: recorder, sendInput: session.sendInput, send: session.send)
            let before = try await recorder.wait(description: "two checked choices") {
                $0.choiceContains("2 selected") && $0.choiceRowFocused("Test")
            }
            session.send(.key(.character("t"), modifiers: .ctrl))
            let themed = try await recorder.wait(after: before.sequence, description: "theme changed with native row focus") {
                $0.raster.cells != before.raster.cells && $0.choiceRowFocused("Test")
                    && $0.hasThemeCanvas(.light)
            }
            #expect(themed.focusedIdentity == before.focusedIdentity)
            surface.updateSurfaceSize(CellSize(width: 36, height: 18))
            session.requestSurfaceRefresh()
            let compact = try await recorder.wait(after: themed.sequence, description: "compact form still navigable") {
                $0.raster.size == CellSize(width: 36, height: 18) && $0.choiceRowFocused("Test")
            }
            #expect(compact.focusedIdentity == before.focusedIdentity)
            #expect(compact.choiceContains("2 selected"))
            #expect(compact.choiceContains("1 hidden"))
            #expect(compact.choiceContains("Save") && compact.choiceContains("Cancel"))
            #expect(compact.choiceContains("^S save") && compact.choiceContains("^Q quit"))
            session.send(.key(.space))
            _ = try await recorder.wait(description: "compact native toggle still works") { $0.choiceContains("1 selected") }
            session.send(.key(.character("s"), modifiers: .ctrl))
            _ = try await recorder.wait(description: "compact save retains hidden Build") {
                $0.choiceContains("Saved: Swift · Build")
            }
        }
    }
}

@MainActor
private func checkChoice(
    _ query: String, label: String, recorder: HostedFrameRecorder,
    sendInput: ([UInt8]) -> Void, send: (InputEvent) -> Void
) async throws {
    sendInput(Array(query.utf8))
    _ = try await recorder.wait(description: "query \(query) is current") { $0.choiceQuery(query) }
    send(.key(.return))
    let row = try await recorder.wait(description: "native \(label) row focused") { $0.choiceRowFocused(label) }
    send(.key(.space))
    _ = try await recorder.wait(after: row.sequence, description: "\(label) checked") {
        $0.raster.lines.contains { $0.contains(label) && $0.contains("[x]") }
    }
}

@MainActor
private func withScheduledChoiceExample(
    perform: @MainActor (ChoiceTestInput, ChoiceTestFrameScheduler, HostedFrameRecorder) async throws -> Void
) async throws {
    let recorder = HostedFrameRecorder()
    let surface = HostedRasterSurface(surfaceSize: CellSize(width: 76, height: 30), appearance: .fallback,
                                      onFrame: { recorder.receive($0) })
    let input = ChoiceTestInput()
    let scheduler = ChoiceTestFrameScheduler()
    let runLoop = SwiftTUIRuntime.RunLoop(
        rootIdentity: Identity(components: ["choice-example-tests"]),
        presentationSurface: surface, terminalInputReader: input, scheduler: scheduler,
        stateContainer: StateContainer(initialState: 0), focusTracker: FocusTracker(), exitKeyBindings: .none
    ) { _, _ in ChoiceExampleView() }
    let run = Task { try await runLoop.run() }
    do {
        try await perform(input, scheduler, recorder)
        input.finish()
        #expect(try await run.value.exitReason == .inputEnded)
    } catch {
        input.finish()
        _ = await run.result
        throw error
    }
}

private final class ChoiceTestInput: TerminalInputReading {
    private let channel = AsyncStream<InputEvent>.makeStream()

    func inputEvents() -> AsyncStream<InputEvent> { channel.stream }

    func sendInput(_ bytes: [UInt8]) {
        var parser = TerminalInputParser()
        send(parser.feed(bytes))
    }

    func send(_ event: InputEvent) { channel.continuation.yield(event) }

    func send(_ events: [InputEvent]) {
        for event in events { send(event) }
    }

    func finish() { channel.continuation.finish() }
}

/// Holds frame acquisition while the input pump delivers a batch across turns.
private final class ChoiceTestFrameScheduler: FrameScheduling {
    private let scheduler = FrameScheduler()
    private let lock = NSLock()
    private var remainingInputs = 0

    private var canRender: Bool { lock.withLock { remainingInputs == 0 } }

    func holdFrames(untilInputCount count: Int) {
        lock.withLock { remainingInputs = count }
    }

    func requestInput() {
        scheduler.requestInput()
        // The final accessibility acknowledgement requests input during dispatch.
        // The run loop acquires frames only after that dispatch returns.
        lock.withLock {
            if remainingInputs > 0 { remainingInputs -= 1 }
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

private struct ChoiceTestApp {
    let draft: ChoiceDraft
    let step: ChoiceExampleView.Step

    nonisolated init() { draft = ChoiceDraft(); step = .language }
    nonisolated init(draft: ChoiceDraft, step: ChoiceExampleView.Step) {
        self.draft = draft
        self.step = step
    }
}

extension ChoiceTestApp: App {
    var body: some Scene {
        WindowGroup(id: "choice-example-tests") {
            ChoiceExampleView(initialDraft: draft, initialStep: step)
        }.exitOnKeys([])
    }
}

@MainActor
private func withChoiceExample(
    draft: ChoiceDraft = ChoiceDraft(), step: ChoiceExampleView.Step = .language,
    perform: @MainActor (HostedSceneSession, HostedRasterSurface, HostedFrameRecorder) async throws -> Void
) async throws {
    let recorder = HostedFrameRecorder()
    let surface = HostedRasterSurface(surfaceSize: CellSize(width: 76, height: 30), appearance: .fallback,
                                      onFrame: { recorder.receive($0) })
    let session = try HostedSceneSession(for: ChoiceTestApp(draft: draft, step: step),
                                        sceneID: "choice-example-tests", surface: surface)
    let run = Task { try await session.start() }
    defer { session.stop() }
    do {
        try await perform(session, surface, recorder)
        session.stop()
        #expect(try await run.value == .inputEnded)
    } catch {
        session.stop()
        _ = await run.result
        throw error
    }
}

private extension SemanticHostFrame {
    func choiceContains(_ text: String) -> Bool { raster.lines.contains { $0.contains(text) } }
    func choiceQuery(_ query: String) -> Bool {
        semantics.accessibilityNodes.contains { $0.role == .textField && $0.control?.value == .text(query) }
    }
    var choiceEditorFocused: Bool {
        semantics.accessibilityNodes.contains { $0.identity == focusedIdentity && $0.role == .textField }
    }
    var choiceResultsFocused: Bool {
        !choiceEditorFocused && semantics.focusRegions.contains { $0.identity == focusedIdentity }
    }
    func choiceRowFocused(_ label: String) -> Bool {
        guard let line = raster.lines.firstIndex(where: { $0.contains(label) }),
              let region = semantics.focusRegions.first(where: { $0.identity == focusedIdentity }) else { return false }
        let labelIsInsideFocusedRegion = line >= region.rect.origin.y && line < region.rect.maxY
        let regionAcceptsActivation = region.focusInteractions == .activate
        return labelIsInsideFocusedRegion && regionAcceptsActivation
    }
}
