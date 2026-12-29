@testable import ChioPerf
import Testing

/// Supplementary implementer checks for report comparison.
struct PerfComparisonTests {
    @Test func detectsChangedCountFrequenciesWithTheSameDistinctCounts() throws {
        let baseline = try Self.report(counts: [1, 1, 1, 1, 1, 1, 2])
        let current = try Self.report(counts: [1, 2, 2, 2, 2, 2, 2])
        let comparison = try PerfComparison(baseline: baseline, current: current.scenarios, measuredRuns: current.measuredRuns)

        #expect(comparison.findings == [
            "sample initial frame count changed",
            "sample interaction frame count changed",
            "sample interaction wake count changed",
        ])
    }

    @Test func ignoresRunOrderWhenCountFrequenciesMatch() throws {
        let baseline = try Self.report(counts: [1, 1, 2])
        let current = try Self.report(counts: [2, 1, 1])
        let comparison = try PerfComparison(baseline: baseline, current: current.scenarios, measuredRuns: current.measuredRuns)

        #expect(comparison.matchedWorkloads == 1)
        #expect(comparison.findings.isEmpty)
    }

    @Test func warnsAboutUnequalRunCounts() throws {
        let baseline = try Self.report(counts: [1, 2])
        let current = try Self.report(counts: [1, 2, 2])
        let comparison = try PerfComparison(baseline: baseline, current: current.scenarios, measuredRuns: current.measuredRuns)

        #expect(comparison.matchedWorkloads == 1)
        #expect(comparison.findings == ["Measured run count differs (baseline 2, current 3)"])
    }

    @Test func rejectsReportsWithDifferentWorkloadFingerprints() throws {
        let baseline = try Self.report(counts: [1])
        let current = try Self.report(counts: [1], fingerprint: "changed")

        let error = #expect(throws: PerfError.self) {
            try PerfComparison(baseline: baseline, current: current.scenarios, measuredRuns: current.measuredRuns)
        }
        #expect(error?.description.hasPrefix("No workloads match the baseline.") == true)
    }

    private static func report(counts: [Int], fingerprint: String = "sample") throws -> PerfReport {
        let latency = try #require(Latency(Array(repeating: 1.0, count: counts.count)))
        let build = PerfBuild(
            chioRevision: "test", chioSourceTree: "test", swiftTUIRevision: "test",
            swiftVersion: "test", manifestSHA256: "test", lockfileSHA256: "test",
            harnessRevision: "test", harnessHasLocalChanges: false, harnessSourceSHA256: "test",
            workloadFingerprint: fingerprint
        )
        let environment = PerfEnvironment(
            machineModel: "test", osVersion: "test", logicalCores: 1, loadAverage: [0, 0, 0], loadWarning: false
        )
        let measurement = PerfMeasurement(
            workload: PerfWorkload(id: "sample", covers: [], columns: 100, rows: 30, interaction: "Pan"),
            workloadFingerprint: fingerprint, harnessInitialization: latency, ready: nil,
            interaction: latency, renderedFrameStep: latency, initialFrames: counts,
            interactionFrames: counts, interactionWakeSteps: counts, multipleFrameSteps: 0, idleWakeRuns: 0
        )
        return PerfReport(
            schema: PerfReport.currentSchema, build: build, environment: environment, measuredRuns: counts.count,
            elapsedSeconds: 1, skipped: [], failures: [], scenarios: [measurement], comparison: nil
        )
    }
}
