@testable import ChioPerf
import SwiftTUI
import Testing

/// Spec-derived evidence for the settling boundary in `Benchmarks/ChioPerf/README.md`.
///
/// After asynchronous readiness, and after each interaction's matching update
/// frame, the runner settles scheduled motion within the virtual settling bound
/// (two seconds or 240 wake steps) before it records frame counts or checks for
/// idle. Motion that comes to rest within the bound must not produce an
/// idle-wake finding. A wake that outlives the bound, including one from finite
/// motion that runs longer than two seconds, must still be reported.
@MainActor
struct PerfScenarioSettlingSpecTests {
    /// SwiftTUI renders an animation every 33 ms, so this finite curve lasts
    /// about 25 frames and ends well inside the two-second bound.
    private static let finiteMotion = Animation.linear(duration: .milliseconds(800))
    /// A finite curve whose frames are still armed at both settling limits.
    private static let motionBeyondBound = Animation.linear(duration: .seconds(10))
    /// A finite curve that outlives the two-second limit but ends in about 91
    /// wakes at the 33 ms cadence, well inside the 240-step limit. Only the
    /// virtual-time limit can report it.
    private static let motionBeyondTimeLimit = Animation.linear(duration: .seconds(3))
    private static let runs = 2

    @Test("Finite motion started by the asynchronous readiness frame is settled, not reported as idle")
    func readinessMotionSettles() async throws {
        let scenario = Self.readinessScenario("spec-readiness-finite", animation: Self.finiteMotion)

        let result = try await scenario.measure(runs: Self.runs, fingerprint: "spec")

        #expect(result.idleWakeRuns == 0)
        #expect(result.ready != nil)
        #expect(result.initialFrames.count == Self.runs)
        // The initial frame count is recorded after settling, so it includes the
        // readiness frame and the animation frames that follow it.
        for frames in result.initialFrames {
            #expect(frames >= 20, "initial frame count \(frames) excludes the settled readiness motion")
        }
        // A static scenario has no interaction and no frame-step latency.
        #expect(result.interaction == nil)
        #expect(result.renderedFrameStep == nil)
    }

    @Test("Finite motion started by an interaction's asynchronous completion is settled, not reported as idle")
    func interactionMotionSettles() async throws {
        let scenario = Self.interactionScenario("spec-interaction-finite", animation: Self.finiteMotion)

        let result = try await scenario.measure(runs: Self.runs, fingerprint: "spec")

        #expect(result.idleWakeRuns == 0)
        #expect(result.interaction != nil)
        // Key dispatch and the update poll present frames in the interaction phase.
        #expect(result.renderedFrameStep != nil)
        #expect(result.interactionFrames.count == Self.runs)
        #expect(result.interactionWakeSteps.count == Self.runs)
        for (frames, wakeSteps) in zip(result.interactionFrames, result.interactionWakeSteps) {
            // Settling after the matching update consumes the animation's wakes,
            // within the 240-step bound.
            #expect(wakeSteps > 0, "settling consumed no wake steps for the update's motion")
            #expect(wakeSteps <= 240)
            // Wake steps are counted separately from frames, and each consumed
            // animation wake presents a frame, as do the key press and the update.
            #expect(frames >= 2)
            #expect(frames >= wakeSteps, "\(frames) frames for \(wakeSteps) wake steps")
        }
        #expect(result.multipleFrameSteps >= 0)
        #expect(result.multipleFrameSteps <= result.renderedFrameStep?.samples ?? 0)
    }

    @Test("Motion that repeats forever after readiness is reported as an idle wake")
    func readinessRepeatingMotionIsReported() async throws {
        let scenario = Self.readinessScenario(
            "spec-readiness-forever", animation: Self.finiteMotion.repeatForever(autoreverses: false)
        )

        let result = try await scenario.measure(runs: Self.runs, fingerprint: "spec")

        #expect(result.idleWakeRuns == Self.runs)
    }

    @Test("Interaction motion that outlives the settling bound is reported as an idle wake")
    func interactionMotionBeyondBoundIsReported() async throws {
        let scenario = Self.interactionScenario("spec-interaction-beyond-bound", animation: Self.motionBeyondBound)

        let result = try await scenario.measure(runs: Self.runs, fingerprint: "spec")

        #expect(result.idleWakeRuns == Self.runs)
        for wakeSteps in result.interactionWakeSteps {
            #expect(wakeSteps <= 240)
        }
    }

    @Test("Interaction motion that outlives two virtual seconds within 240 wakes is reported as an idle wake")
    func interactionMotionBeyondTimeLimitIsReported() async throws {
        let scenario = Self.interactionScenario(
            "spec-interaction-beyond-time-limit", animation: Self.motionBeyondTimeLimit
        )

        let result = try await scenario.measure(runs: Self.runs, fingerprint: "spec")

        #expect(result.idleWakeRuns == Self.runs)
        // The step limit cannot have ended settling: the whole curve needs
        // fewer than 240 wakes.
        for wakeSteps in result.interactionWakeSteps {
            #expect(wakeSteps < 240)
        }
    }

    @Test("Readiness motion that outlives two virtual seconds within 240 wakes is reported as an idle wake")
    func readinessMotionBeyondTimeLimitIsReported() async throws {
        let scenario = Self.readinessScenario("spec-readiness-beyond-time-limit", animation: Self.motionBeyondTimeLimit)

        let result = try await scenario.measure(runs: Self.runs, fingerprint: "spec")

        #expect(result.idleWakeRuns == Self.runs)
    }

    private static func readinessScenario(_ id: String, animation: Animation) -> PerfScenario {
        PerfScenario(
            id, covers: ["SettlingSpec"], width: 40, height: 4,
            waitsFor: { lines in lines.contains { $0.contains("status ready") } },
            content: { ReadinessMotion(animation: animation) }
        )
    }

    private static func interactionScenario(_ id: String, animation: Animation) -> PerfScenario {
        PerfScenario(
            id, covers: ["SettlingSpec"], width: 40, height: 4,
            keys: [KeyPress(.character("g"))], interaction: "Start work with g", expected: "phase done",
            waitsForUpdate: { _, lines in lines.contains { $0.contains("phase done") } },
            content: { InteractionMotion(animation: animation) }
        )
    }
}

/// Draws an animated level as text, so every animation frame changes the raster.
private struct MotionLevel: View, Animatable {
    var level: Double

    nonisolated var animatableData: Double {
        get { level }
        set { level = newValue }
    }

    var body: some View {
        Text("level \(Int((level * 1_000).rounded()))")
    }
}

/// Becomes ready after asynchronous work, and the completion starts motion.
private struct ReadinessMotion: View {
    let animation: Animation
    @State private var isReady = false
    @State private var level = 0.0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(isReady ? "status ready" : "status loading")
            MotionLevel(level: level)
        }
        .task {
            try? await Task.sleep(for: .milliseconds(5))
            withAnimation(animation) {
                isReady = true
                level = 1
            }
        }
    }
}

/// A key press starts asynchronous work, and its completion starts motion.
private struct InteractionMotion: View {
    let animation: Animation
    @State private var phase = "idle"
    @State private var level = 0.0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("phase \(phase)")
                .focusable()
                .onKeyPress(.character("g")) { _ in
                    phase = "working"
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(5))
                        withAnimation(animation) {
                            phase = "done"
                            level = 1
                        }
                    }
                    return .handled
                }
            MotionLevel(level: level)
        }
    }
}
