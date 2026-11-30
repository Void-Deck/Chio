@testable import ChioPerf
import Foundation
import Testing

@MainActor
struct PerfScenarioTests {
    @Test("The file-picker workload reports no wake after settling")
    func filePickerReportsNoIdleWake() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let catalog = try PerfCatalog(directory: directory)
        let scenario = try #require(catalog.scenarios.first { $0.workload.id == "file-picker-100" })

        let result = try await scenario.measure(runs: 1, fingerprint: "test")

        #expect(result.idleWakeRuns == 0)
    }
}
