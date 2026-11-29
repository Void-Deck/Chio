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

struct PerfEnvironment: Codable {
    let revision: String
    let swiftTUIRevision: String
    let machineModel: String
    let osVersion: String
    let swiftVersion: String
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
    let firstFrame: Latency
    let ready: Latency?
    let interaction: Latency?
    let renderedFrameStep: Latency?
    let initialFrames: [Int]
    let interactionFrames: [Int]
    let interactionWakeSteps: [Int]
    let multipleFrameSteps: Int
    let idleWakeRuns: Int

    var cost: Double {
        max(firstFrame.medianMS, ready?.medianMS ?? 0, interaction?.medianMS ?? 0)
    }

    var flags: [String] {
        var findings: [String] = []
        if firstFrame.p95MS > 100 { findings.append("initial p95 > 100 ms") }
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
    static let currentSchema = 1
    let schema: Int
    let environment: PerfEnvironment
    let measuredRuns: Int
    let elapsedSeconds: Double
    let skipped: [SkippedWorkload]
    let failures: [PerfFailure]
    let scenarios: [PerfMeasurement]
    let comparison: PerfComparison?
}

struct PerfComparison: Codable {
    let baselineRevision: String
    let findings: [String]

    init(baseline: PerfReport, current: [PerfMeasurement]) {
        baselineRevision = baseline.environment.revision
        var changes: [String] = []
        for result in current {
            let id = result.workload.id
            guard let prior = baseline.scenarios.first(where: { $0.workload.id == id }) else {
                changes.append("\(id) has no baseline result")
                continue
            }
            guard prior.workload == result.workload else {
                changes.append("\(id) workload differs from baseline")
                continue
            }
            Self.checkMedian("initial", result.firstFrame, prior.firstFrame, id: id, changes: &changes)
            Self.checkMedian("ready", result.ready, prior.ready, id: id, changes: &changes)
            Self.checkMedian("interaction", result.interaction, prior.interaction, id: id, changes: &changes)
            Self.checkMedian("frame", result.renderedFrameStep, prior.renderedFrameStep, id: id, changes: &changes)
            if Set(result.initialFrames) != Set(prior.initialFrames) {
                changes.append("\(id) initial frame count changed")
            }
            if Set(result.interactionFrames) != Set(prior.interactionFrames) {
                changes.append("\(id) interaction frame count changed")
            }
            if Set(result.interactionWakeSteps) != Set(prior.interactionWakeSteps) {
                changes.append("\(id) interaction wake count changed")
            }
        }
        let currentIDs = Set(current.map(\.workload.id))
        for prior in baseline.scenarios where !currentIDs.contains(prior.workload.id) {
            changes.append("\(prior.workload.id) has no current result")
        }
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
