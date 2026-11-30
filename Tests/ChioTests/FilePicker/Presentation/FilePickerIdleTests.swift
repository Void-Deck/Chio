import Chio
import Foundation
import SwiftTUIRuntime
@_spi(Testing) import SwiftTUITestSupport
import Testing

@MainActor
struct FilePickerIdleTests {
    @Test("FilePicker comes to rest after loading a directory")
    func directoryLoadSettles() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("Ready.swift")
        try Data().write(to: file)

        let harness = try RunLoopTestHarness(size: CellSize(width: 100, height: 30)) {
            FilePicker(directory: directory, selection: .constant(nil)).style(.default)
        }
        defer { harness.shutdown() }
        try StyleMotionDriver.runToRest(harness)

        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !harness.lines.contains(where: { $0.contains(file.lastPathComponent) }) {
            try #require(ContinuousClock.now < deadline, "The directory entry never appeared")
            try await Task.sleep(for: .milliseconds(1))
            try harness.advance(by: .zero)
        }

        try harness.advance(by: StyleMotionRules.duration + StyleMotionRules.cadence)
        #expect(harness.nextWake == nil)
        let idleFrames = try harness.advance(by: .seconds(2))
        #expect(idleFrames == 0)
    }
}
