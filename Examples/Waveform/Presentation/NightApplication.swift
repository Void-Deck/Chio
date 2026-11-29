import SwiftTUI

struct NightApplication {
    private let content: NightExampleView?
    private let capturesKeyFrames: Bool

    nonisolated init() {
        content = nil
        capturesKeyFrames = false
    }

    nonisolated init(content: NightExampleView, capturesKeyFrames: Bool = false) {
        self.content = content
        self.capturesKeyFrames = capturesKeyFrames
    }
}

extension NightApplication: SwiftTUIRuntime.App {
    var body: some Scene {
        WindowGroup("Waveform example") {
            if let content {
                if capturesKeyFrames {
                    content.environment(\.accessibilityReduceMotion, true)
                } else {
                    content
                }
            }
            else { Text("Run chio-waveform from the repository root.") }
        }
    }
}
