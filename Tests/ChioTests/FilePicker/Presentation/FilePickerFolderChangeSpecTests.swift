import Chio
import Foundation
import SwiftTUIRuntime
import Testing

/// Spec test for the picker's highlighted item when the user changes folder.
@MainActor
struct FilePickerFolderChangeSpecTests {
    @Test("Leaving an empty folder does not bring back the item highlighted before entering it")
    func emptyFolderRoundTrip() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("chio-folder-change-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for night in ["Night 1", "Night 2"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(night, isDirectory: true),
                                                    withIntermediateDirectories: true)
        }

        let recorder = HostedFrameRecorder()
        let surface = HostedRasterSurface(surfaceSize: CellSize(width: 64, height: 20), appearance: .fallback,
                                          onFrame: { recorder.receive($0) })
        let session = try HostedSceneSession(for: NightPickerApp(directory: root), sceneID: "night-picker",
                                             surface: surface)
        let run = Task { try await session.start() }
        defer { session.stop() }

        _ = try await recorder.wait(description: "the first folder is highlighted") {
            $0.highlights("Night 1") && $0.isResultListFocused
        }
        session.send(.key(.arrowDown))
        _ = try await recorder.wait(description: "the second folder is highlighted") { $0.highlights("Night 2") }

        session.send(.key(.return))
        let emptyFolder = try await recorder.wait(description: "the second folder is open and empty") {
            $0.shows("This folder is empty.")
        }
        #expect(!emptyFolder.isButtonEnabled("Choose"))

        // The picker has far fewer than twelve controls, so Tab reaches Parent well within this limit.
        for _ in 0..<12 where recorder.latest?.isButtonFocused("Parent") != true {
            let focus = recorder.latest?.focusedIdentity
            session.send(.key(.tab))
            _ = try await recorder.wait(description: "Tab moves the focus") { $0.focusedIdentity != focus }
        }
        try #require(recorder.latest?.isButtonFocused("Parent") == true, "Tab did not reach Parent")
        session.send(.key(.return))
        let returned = try await recorder.wait(description: "both folders are listed again with one highlighted") {
            $0.shows("2 of 2 items") && ($0.highlights("Night 1") || $0.highlights("Night 2"))
        }
        #expect(returned.highlights("Night 1"))

        session.stop()
        #expect(try await run.value == .inputEnded)
    }
}

private struct NightPickerApp {
    let directory: URL

    nonisolated init() { directory = FileManager.default.temporaryDirectory }
    nonisolated init(directory: URL) { self.directory = directory }
}

extension NightPickerApp: App {
    var body: some Scene {
        WindowGroup(id: "night-picker") {
            FilePicker(directory: directory, selection: .constant(nil)).style(.default)
        }.exitOnKeys([])
    }
}

private extension SemanticHostFrame {
    var isResultListFocused: Bool {
        semantics.focusRegions.contains { $0.identity == focusedIdentity }
            && !semantics.accessibilityNodes.contains {
                $0.identity == focusedIdentity && ($0.role == .textField || $0.role == .button)
            }
    }

    func shows(_ text: String) -> Bool { raster.lines.contains { $0.contains(text) } }

    func highlights(_ name: String) -> Bool { raster.lines.contains { $0.contains("›") && $0.contains(name) } }

    func isButtonFocused(_ label: String) -> Bool {
        semantics.accessibilityNodes.contains { $0.identity == focusedIdentity && $0.role == .button && $0.label == label }
    }

    func isButtonEnabled(_ label: String) -> Bool {
        semantics.accessibilityNodes.contains { $0.role == .button && $0.label == label && $0.isEnabled }
    }
}
