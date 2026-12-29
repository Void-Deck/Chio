#if canImport(Darwin)
import Chio
import Darwin
import SwiftTUIRuntime
import Testing

#if DEBUG
private let isReleaseBuild = false
#else
private let isReleaseBuild = true
#endif

/// `.style(_:)` must leave a small screen renderable with 512 KB of stack, which is what a macOS background thread has.
///
/// A stack overflow ends the process, so each render runs in a process of its own, on the main thread as
/// SwiftTUI requires. Debug builds use several times more stack, and the promise is for release builds only.
@Suite(.enabled(if: isReleaseBuild, "Stack use is promised for release builds"))
struct StyleStackUseSpecTests {
    // The 4 MB runs render the same screens the same way. While they pass, a failure
    // at 512 KB can only come from the size of the stack.
    @Test("A small styled screen renders with a background thread's stack, alone and inside another style",
          arguments: [false, true], [512, 4_096])
    func smallScreen(isNested: Bool, stackKilobytes: Int) async {
        await #expect(processExitsWith: .success, """
        A small screen under \(isNested ? "two nested .style modifiers" : "one .style modifier") did not finish \
        rendering with \(stackKilobytes) KB of stack. SIGSEGV or SIGBUS means that the stack overflowed.
        """) { @MainActor [isNested, stackKilobytes] in
            let settings = SettingsScreen().style(.btop)
            let surface = withStackLeft(kilobytes: stackKilobytes) {
                let proposal = ProposedSize(width: 40, height: 24)
                return isNested
                    ? DefaultRenderer().render(VStack { settings }.style(.light), proposal: proposal).rasterSurface
                    : DefaultRenderer().render(settings, proposal: proposal).rasterSurface
            }
            for text in ["Settings", "Alerts", "Ada", "Weekly summary", "Save", "Cancel"] {
                #expect(surface.lines.contains { $0.contains(text) }, "\(text) is missing from the screen")
            }
        }
    }
}

/// Runs `work` deep enough in the main thread's stack to leave it only `kilobytes`.
@MainActor
private func withStackLeft<Value>(kilobytes: Int, _ work: @MainActor () -> Value) -> Value {
    // Each call keeps 1 KB of stack until the calls below it return.
    withUnsafeTemporaryAllocation(byteCount: 1_024, alignment: 16) { space in
        let thread = pthread_self()
        let stackEnd = Int(bitPattern: pthread_get_stackaddr_np(thread)) - pthread_get_stacksize_np(thread)
        let bytesLeft = Int(bitPattern: space.baseAddress) - stackEnd
        return bytesLeft > kilobytes * 1_024 ? withStackLeft(kilobytes: kilobytes, work) : work()
    }
}

private struct SettingsScreen: View {
    var body: some View {
        GroupBox("Settings") {
            VStack(alignment: .leading) {
                List(["Alerts", "Devices", "Reports"], id: \.self, selection: .constant("Alerts")) { Text($0) }
                    .frame(height: 5)
                TextField("Name", text: .constant("Ada"))
                Toggle("Weekly summary", isOn: .constant(true))
                HStack {
                    Button("Save") {}
                    Button("Cancel") {}
                }
            }
        }
    }
}
#endif
