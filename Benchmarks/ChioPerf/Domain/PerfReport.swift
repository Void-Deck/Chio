struct Latency: Codable {
    let medianMS: Double
    let p95MS: Double
    let samples: Int

    init?(_ values: [Double]) {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return nil }
        samples = sorted.count
        let middle = samples / 2
        medianMS = samples.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
        let rank = samples - samples / 20
        p95MS = sorted[rank - 1]
    }
}

struct PerfBuild: Codable {
    let chioRevision: String
    let chioSourceTree: String
    let swiftTUIRevision: String
    let swiftVersion: String
    let manifestSHA256: String
    let lockfileSHA256: String
    let harnessRevision: String
    let harnessHasLocalChanges: Bool
    let harnessSourceSHA256: String
    let workloadFingerprint: String
}

struct PerfEnvironment: Codable {
    let machineModel: String
    let osVersion: String
    let logicalCores: Int
    let loadAverage: [Double]
    let loadWarning: Bool
}

struct PerfWorkload: Codable, Equatable {
    let id: String
    let covers: [String]
    let columns: Int
    let rows: Int
    let interaction: String?
}

struct PerfMeasurement: Codable {
    let workload: PerfWorkload
    let workloadFingerprint: String
    let harnessInitialization: Latency
    let ready: Latency?
    let interaction: Latency?
    let renderedFrameStep: Latency?
    let initialFrames: [Int]
    let interactionFrames: [Int]
    let interactionWakeSteps: [Int]
    let multipleFrameSteps: Int
    let idleWakeRuns: Int

    var cost: Double {
        max(harnessInitialization.medianMS, ready?.medianMS ?? 0, interaction?.medianMS ?? 0)
    }

    var flags: [String] {
        var findings: [String] = []
        if harnessInitialization.p95MS > 100 { findings.append("initial p95 > 100 ms") }
        if let ready, ready.p95MS > 100 { findings.append("ready p95 > 100 ms") }
        if let interaction, interaction.p95MS > 16 { findings.append("interaction p95 > 16 ms") }
        if let renderedFrameStep, renderedFrameStep.p95MS > 8 { findings.append("frame p95 > 8 ms") }
        if idleWakeRuns > 0 { findings.append("pending idle wake in \(idleWakeRuns) runs") }
        if Set(initialFrames).count > 1 || Set(interactionFrames).count > 1 || Set(interactionWakeSteps).count > 1 {
            findings.append("frame or wake counts varied")
        }
        return findings
    }
}

struct SkippedWorkload: Codable {
    let component: String
    let reason: String
}

struct PerfFailure: Codable {
    let scenario: String
    let reason: String
}

struct PerfReport: Codable {
    static let currentSchema = 2
    let schema: Int
    let build: PerfBuild
    let environment: PerfEnvironment
    let measuredRuns: Int
    let elapsedSeconds: Double
    let skipped: [SkippedWorkload]
    let failures: [PerfFailure]
    let scenarios: [PerfMeasurement]
    let comparison: PerfComparison?
}

struct PerfComparison: Codable {
    let baselineBuild: PerfBuild
    let matchedWorkloads: Int
    let differentWorkloads: [String]
    let missingResults: [String]
    let findings: [String]

    init(baseline: PerfReport, current: [PerfMeasurement], measuredRuns: Int) throws(PerfError) {
        baselineBuild = baseline.build
        let priorByID = Dictionary(uniqueKeysWithValues: baseline.scenarios.map { ($0.workload.id, $0) })
        var matched = 0
        var different: [String] = []
        var missing: [String] = []
        var changes: [String] = []
        let sameRunCount = baseline.measuredRuns == measuredRuns
        if !sameRunCount {
            changes.append("Measured run count differs (baseline \(baseline.measuredRuns), current \(measuredRuns))")
        }
        for result in current {
            let id = result.workload.id
            guard let prior = priorByID[id] else {
                missing.append("\(id) has no baseline result")
                continue
            }
            guard prior.workload == result.workload, prior.workloadFingerprint == result.workloadFingerprint else {
                different.append(id)
                continue
            }
            matched += 1
            Self.checkMedian("harness initialization", result.harnessInitialization, prior.harnessInitialization, id: id, changes: &changes)
            Self.checkMedian("ready", result.ready, prior.ready, id: id, changes: &changes)
            Self.checkMedian("interaction", result.interaction, prior.interaction, id: id, changes: &changes)
            Self.checkMedian("frame", result.renderedFrameStep, prior.renderedFrameStep, id: id, changes: &changes)
            guard sameRunCount else { continue }
            if result.initialFrames.sorted() != prior.initialFrames.sorted() {
                changes.append("\(id) initial frame count changed")
            }
            if result.interactionFrames.sorted() != prior.interactionFrames.sorted() {
                changes.append("\(id) interaction frame count changed")
            }
            if result.interactionWakeSteps.sorted() != prior.interactionWakeSteps.sorted() {
                changes.append("\(id) interaction wake count changed")
            }
        }
        guard matched > 0 else { throw .noMatchingWorkloads }
        let currentIDs = Set(current.map(\.workload.id))
        for prior in baseline.scenarios where !currentIDs.contains(prior.workload.id) {
            missing.append("\(prior.workload.id) has no current result")
        }
        matchedWorkloads = matched
        differentWorkloads = different
        missingResults = missing
        findings = changes
    }

    private static func checkMedian(_ metric: String, _ value: Latency?, _ baseline: Latency?,
                                    id: String, changes: inout [String]) {
        guard let value, let baseline else {
            if (value == nil) != (baseline == nil) { changes.append("\(id) \(metric) availability changed") }
            return
        }
        if value.medianMS > baseline.medianMS * 1.2 {
            changes.append("\(id) \(metric) median regressed by more than 20%")
        }
    }
}
