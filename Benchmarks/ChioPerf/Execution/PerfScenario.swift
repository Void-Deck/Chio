import SwiftTUI
@_spi(Testing) import SwiftTUITestSupport

enum PerfError: Error, CustomStringConvertible {
    case invalidArguments
    case releaseRequired
    case missingBuildProvenance
    case invalidBuildProvenance
    case unknownScenario(String)
    case invalidBaseline
    case noMatchingWorkloads
    case noMeasurements(String)
    case missingContent(String, [String])
    case scenarioFailures(Int)
    case preparationTimeout(String)

    var description: String {
        switch self {
        case .invalidArguments: "Usage: ChioPerf --output RESULTS.json [--runs N] [--scenario PREFIX] [--compare BASELINE.json]"
        case .releaseRequired: "ChioPerf requires a release build (-c release)."
        case .missingBuildProvenance: "Use Scripts/perf/run-baseline.sh to build ChioPerf with provenance."
        case .invalidBuildProvenance: "Embedded build provenance is invalid."
        case .unknownScenario(let prefix): "No scenario starts with \(prefix)."
        case .invalidBaseline: "Baseline has an unsupported schema or duplicate scenario IDs."
        case .noMatchingWorkloads:
            "No workloads match the baseline. Measure the same scenario in both reports with the same harness."
        case .noMeasurements(let id): "\(id) recorded no initial render measurements."
        case .missingContent(let id, let lines):
            "\(id) did not present its expected content. Raster excerpt: \(lines.joined(separator: " | "))"
        case .scenarioFailures(let count): "\(count) scenarios failed. See the results for details."
        case .preparationTimeout(let id): "\(id) did not present completed content within 10 seconds."
        }
    }
}

@MainActor
struct PerfScenario {
    let workload: PerfWorkload
    private let sample: () async throws -> PerfSample

    init<Content: View>(
        _ id: String, covers: [String], width: Int = 100, height: Int = 30,
        keys: [KeyPress] = [], interaction: String? = nil, expected: String? = nil,
        checksFirstKey: Bool = false,
        initialContent: (([String]) -> Bool)? = nil, waitsFor readiness: (([String]) -> Bool)? = nil,
        waitsForUpdate: (([String], [String]) -> Bool)? = nil,
        finalContent: (([String]) -> Bool)? = nil,
        content: @escaping () -> Content
    ) {
        workload = PerfWorkload(id: id, covers: covers, columns: width, rows: height, interaction: interaction)
        sample = {
            let size = CellSize(width: width, height: height)
            let started = ContinuousClock.now
            let harness = try RunLoopTestHarness(size: size, content: content)
            let initialization = started.duration(to: .now).milliseconds
            defer { harness.shutdown() }
            var probe = FrameProbe()
            try probe.settle(harness)
            let ready: Double?
            if let readiness {
                try await probe.awaitFrame(harness, id: id, since: started, matching: readiness)
                ready = started.duration(to: .now).milliseconds
                // The first ready raster can start animations, such as Choose
                // becoming enabled when the file picker finishes loading.
                try probe.settle(harness)
            } else {
                ready = nil
            }
            if let initialContent, !initialContent(harness.lines) { throw PerfError.missingContent(id, rasterExcerpt(harness.lines)) }
            let initialFrames = harness.frameCount
            let initialIdleWake = harness.nextWake != nil
            let originalLines = keys.isEmpty ? [] : harness.lines
            probe = FrameProbe()
            var checkpointLines: [String]?
            var checkpointDuration: Duration = .zero
            let updateBegan = ContinuousClock.now
            for (index, key) in keys.enumerated() {
                try probe.step(harness) { try harness.press(key) }
                try probe.settle(harness)
                if checksFirstKey && index == 0 {
                    let checkpointBegan = ContinuousClock.now
                    let lines = harness.lines
                    guard lines != originalLines else {
                        throw PerfError.missingContent("\(id) after first key", rasterExcerpt(lines))
                    }
                    checkpointLines = lines
                    checkpointDuration = checkpointBegan.duration(to: .now)
                }
            }
            if let waitsForUpdate {
                try await probe.awaitFrame(harness, id: id, since: updateBegan) { lines in
                    waitsForUpdate(originalLines, lines)
                }
                try probe.settle(harness)
            }
            let update = keys.isEmpty ? nil : (updateBegan.duration(to: .now) - checkpointDuration).milliseconds
            if !keys.isEmpty {
                let lines = harness.lines
                let previousLines = checkpointLines ?? originalLines
                let changed = lines != previousLines
                let matches = expected.map { marker in lines.contains { $0.contains(marker) } } ?? true
                if !changed || !matches || finalContent?(lines) == false {
                    throw PerfError.missingContent(id, rasterExcerpt(lines))
                }
            }
            return PerfSample(
                harnessInitialization: initialization, ready: ready, interaction: update,
                frameStepMilliseconds: probe.frameStepMilliseconds,
                initialFrames: initialFrames, interactionFrames: harness.frameCount - initialFrames,
                wakeSteps: probe.wakeSteps, multipleFrameSteps: probe.multipleFrameSteps,
                idleWake: initialIdleWake || harness.nextWake != nil
            )
        }
    }

    func measure(runs: Int, fingerprint: String) async throws -> PerfMeasurement {
        _ = try await sample()
        var samples: [PerfSample] = []
        for _ in 0..<runs { samples.append(try await sample()) }
        guard let harnessInitialization = Latency(samples.map(\.harnessInitialization)) else { throw PerfError.noMeasurements(workload.id) }
        return PerfMeasurement(
            workload: workload, workloadFingerprint: fingerprint, harnessInitialization: harnessInitialization, ready: Latency(samples.compactMap(\.ready)),
            interaction: Latency(samples.compactMap(\.interaction)),
            renderedFrameStep: Latency(samples.flatMap(\.frameStepMilliseconds)), initialFrames: samples.map(\.initialFrames),
            interactionFrames: samples.map(\.interactionFrames), interactionWakeSteps: samples.map(\.wakeSteps),
            multipleFrameSteps: samples.reduce(0) { $0 + $1.multipleFrameSteps },
            idleWakeRuns: samples.count { $0.idleWake }
        )
    }
}

private struct PerfSample {
    let harnessInitialization: Double
    let ready: Double?
    let interaction: Double?
    let frameStepMilliseconds: [Double]
    let initialFrames: Int
    let interactionFrames: Int
    let wakeSteps: Int
    let multipleFrameSteps: Int
    let idleWake: Bool
}

@MainActor
private struct FrameProbe {
    private(set) var frameStepMilliseconds: [Double] = []
    private(set) var wakeSteps = 0
    private(set) var multipleFrameSteps = 0

    mutating func step<Content: View>(_ harness: RunLoopTestHarness<Content>, operation: () throws -> Void) rethrows {
        let before = harness.frameCount
        let began = ContinuousClock.now
        try operation()
        let elapsed = began.duration(to: .now).milliseconds
        let frames = harness.frameCount - before
        if frames > 0 { frameStepMilliseconds.append(elapsed) }
        if frames > 1 { multipleFrameSteps += 1 }
    }

    mutating func settle<Content: View>(_ harness: RunLoopTestHarness<Content>) throws {
        let deadline = harness.now.advanced(by: .seconds(2))
        for _ in 0..<240 {
            guard let wake = harness.nextWake, wake <= deadline else { return }
            try step(harness) { _ = try harness.advanceToNextWake() }
            wakeSteps += 1
        }
    }

    mutating func awaitFrame<Content: View>(
        _ harness: RunLoopTestHarness<Content>, id: String, since start: ContinuousClock.Instant,
        matching: ([String]) -> Bool
    ) async throws {
        let deadline = start.advanced(by: .seconds(10))
        while !matching(harness.lines) {
            guard ContinuousClock.now < deadline else { throw PerfError.preparationTimeout(id) }
            // Yield to SwiftTUI's scene task, then present only a frame it actually invalidated.
            try await Task.sleep(for: .milliseconds(1))
            try step(harness) { _ = try harness.advance(by: .zero) }
        }
    }
}

extension Duration {
    var milliseconds: Double {
        Double(components.seconds) * 1000 + Double(components.attoseconds) / 1e15
    }
}

private func rasterExcerpt(_ lines: [String]) -> [String] {
    let visible = lines.filter { !$0.allSatisfy(\.isWhitespace) }
    return (visible.prefix(4) + visible.dropFirst(4).suffix(4)).map { String($0.prefix(100)) }
}
