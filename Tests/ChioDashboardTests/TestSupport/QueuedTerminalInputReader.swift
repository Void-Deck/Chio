import SwiftTUIRuntime

final class QueuedTerminalInputReader {
    private let channel = AsyncStream<InputEvent>.makeStream()

    func sendInput(_ bytes: [UInt8]) {
        var parser = TerminalInputParser()
        send(parser.feed(bytes))
    }

    func send(_ event: InputEvent) { channel.continuation.yield(event) }

    func send(_ events: [InputEvent]) {
        for event in events { send(event) }
    }

    func finish() { channel.continuation.finish() }
}

extension QueuedTerminalInputReader: TerminalInputReading {
    func inputEvents() -> AsyncStream<InputEvent> { channel.stream }
}
