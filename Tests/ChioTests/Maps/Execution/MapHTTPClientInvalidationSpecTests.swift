@testable import Chio
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Synchronization
import Testing
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Spec-derived evidence for the map transfer lifecycle in
/// `Docs/Decisions/OnlineMaps.md`: each transfer completes its caller exactly
/// once, only after one terminal acknowledgement, on every success and rejection
/// path, and its URLSession is torn down so no transport connection outlives it.
struct MapHTTPClientInvalidationSpecTests {
    @Test("Success paths acknowledge exactly once before releasing the caller")
    func successPathsAcknowledgeOnceBeforeRelease() async throws {
        try await withFixture { fixture in
            for (path, resource, bytes) in [("/ok", MapHTTPClient.Resource.tile, 2), ("/empty", .tile, 0),
                                            ("/redirect", .tile, 2), ("/json", .catalog, 2)] {
                let outcome = try await observe("success \(path)") {
                    try await MapHTTPClient.fetch(try fixture.url(path), resource: resource, onTerminalAcknowledgement: $0).data.count
                }
                #expect(outcome.error == nil, "\(path)")
                #expect(outcome.byteCount == bytes, "\(path)")
                #expect(outcome.events == [.acknowledged, .released], "\(path)")
            }
            for status in [200, 400] {
                let outcome = try await observe("routing \(status)") {
                    try await MapHTTPClient.fetchResponse(try fixture.url("/routing?status=\(status)"), resource: .routing,
                        userAgent: "Chio Spec Tests", timeout: 5, onTerminalAcknowledgement: $0).data.count
                }
                #expect(outcome.error == nil)
                #expect(outcome.events == [.acknowledged, .released])
            }
        }
    }

    @Test("Every rejection path cancels once, acknowledges once and then releases the caller", arguments: Rejection.allCases)
    func rejectionAcknowledgesOnceBeforeRelease(_ rejection: Rejection) async throws {
        try await withFixture { fixture in
            let outcome = try await observe("reject \(rejection)") {
                try await rejection.fetch(fixture, onTerminalAcknowledgement: $0)
            }
            let error = try #require(outcome.error, "\(rejection) was admitted")
            #expect(rejection.matches(error), "\(rejection) threw \(error)")
            #expect(outcome.events == [.acknowledged, .released])
        }
    }

    @Test("In-flight cancellation acknowledges once before releasing the caller")
    func inFlightCancellation() async throws {
        try await withFixture { fixture in
            let outcome = try await observe("in-flight cancellation", cancelAfter: [.milliseconds(150)]) {
                try await MapHTTPClient.fetch(try fixture.url("/slow"), resource: .tile, onTerminalAcknowledgement: $0).data.count
            }
            #expect(outcome.error is CancellationError, "\(String(describing: outcome.error))")
            #expect(outcome.events == [.acknowledged, .released])
        }
    }

    @Test("A task cancelled before its transfer starts is released once and never acknowledged twice")
    func cancellationBeforeStart() async throws {
        try await withFixture { fixture in
            let outcome = try await observe("cancel before start", cancelAfter: [.zero], cancelFirst: true) {
                try await MapHTTPClient.fetch(try fixture.url("/ok"), resource: .tile, onTerminalAcknowledgement: $0).data.count
            }
            #expect(outcome.error is CancellationError)
            #expect(outcome.events == [.released] || outcome.events == [.acknowledged, .released])
        }
    }

    @Test("Repeated concurrent cancellation during each rejection completes once", arguments: Rejection.allCases)
    func repeatedCancellationDuringRejection(_ rejection: Rejection) async throws {
        try await withFixture { fixture in
            for round in 0..<4 {
                let delays = (0..<8).map { Duration.milliseconds((round * 5 + $0 * 3) % 40) }
                let outcome = try await observe("\(rejection) round \(round)", cancelAfter: delays) {
                    try await rejection.fetch(fixture, onTerminalAcknowledgement: $0)
                }
                let error = try #require(outcome.error, "\(rejection) was admitted")
                #expect(rejection.matches(error) || error is CancellationError, "\(rejection) threw \(error)")
                #expect(outcome.events == [.acknowledged, .released] || (error is CancellationError && outcome.events == [.released]),
                        "\(rejection) round \(round): \(outcome.events)")
            }
        }
    }

    @Test("Stress: concurrent rejections racing repeated cancellation each complete exactly once")
    func rejectionCancellationStress() async throws {
        try await withFixture { fixture in
            let cases = Rejection.allCases
            for batch in 0..<8 {
                let outcomes = try await withThrowingTaskGroup(of: (Rejection, Outcome).self) { group in
                    for slot in 0..<8 {
                        let rejection = cases[(batch * 8 + slot) % cases.count]
                        let delays = (0..<3).map { Duration.milliseconds((batch * 11 + slot * 7 + $0 * 13) % 60) }
                        group.addTask {
                            (rejection, try await self.observe("stress \(rejection)", timeout: .seconds(10), cancelAfter: delays) {
                                try await rejection.fetch(fixture, onTerminalAcknowledgement: $0)
                            })
                        }
                    }
                    return try await group.reduce(into: []) { $0.append($1) }
                }
                #expect(outcomes.count == 8)
                for (rejection, outcome) in outcomes {
                    let error = try #require(outcome.error, "\(rejection) was admitted")
                    #expect(rejection.matches(error) || error is CancellationError, "\(rejection) threw \(error)")
                    let isAcknowledgedOnce = outcome.events == [.acknowledged, .released]
                    let isCancelledBeforeStart = error is CancellationError && outcome.events == [.released]
                    #expect(isAcknowledgedOnce || isCancelledBeforeStart, "\(rejection): \(outcome.events)")
                }
            }
            try await expectNoRetainedConnections(fixture, phase: "after stress")
        }
    }

    /// Indirect evidence for session teardown. Each transfer owns an ephemeral
    /// session; the fixture keeps HTTP/1.1 connections alive, so only a torn-down
    /// session closes an idle successful connection. This proves teardown happens
    /// at least once per transfer, not that invalidation is requested exactly once.
    @Test("Completed transfers retain no server connection after their sessions are torn down")
    func completedTransfersReleaseConnections() async throws {
        try await withFixture { fixture in
            try await expectNoRetainedConnections(fixture, phase: "baseline")
            for _ in 0..<6 {
                let outcome = try await observe("keep-alive success") {
                    try await MapHTTPClient.fetch(try fixture.url("/ok"), resource: .tile, onTerminalAcknowledgement: $0).data.count
                }
                #expect(outcome.events == [.acknowledged, .released])
            }
            try await expectNoRetainedConnections(fixture, phase: "after successes")
            for rejection in Rejection.allCases {
                _ = try await observe("keep-alive \(rejection)") {
                    try await rejection.fetch(fixture, onTerminalAcknowledgement: $0)
                }
            }
            try await expectNoRetainedConnections(fixture, phase: "after rejections")
        }
    }

    // MARK: - Rejection paths named by the specification

    enum Rejection: String, CaseIterable, CustomStringConvertible, Sendable {
        case httpStatus, routingStatus, mime, declaredOversize, streamedOversize, decompressedOversize
        case crossHostRedirect, schemeRedirect, redirectLoop, deadline
        var description: String { rawValue }

        func fetch(_ fixture: Fixture, onTerminalAcknowledgement: @escaping @Sendable () -> Void) async throws -> Int {
            let (path, resource, timeout): (String, MapHTTPClient.Resource, TimeInterval) = switch self {
            case .httpStatus: ("/status", .tile, 5)
            case .routingStatus: ("/routing?status=429", .routing, 5)
            case .mime: ("/mime", .tile, 5)
            case .declaredOversize: ("/oversize-header", .tile, 5)
            case .streamedOversize: ("/oversize-stream", .tile, 5)
            case .decompressedOversize: ("/gzip", .catalog, 5)
            case .crossHostRedirect: ("/cross-host", .tile, 5)
            case .schemeRedirect: ("/scheme", .tile, 5)
            case .redirectLoop: ("/loop", .tile, 5)
            case .deadline: ("/slow", .tile, 0.3)
            }
            let response = try await MapHTTPClient.fetchResponse(try fixture.url(path), resource: resource, userAgent: "Chio Spec Tests",
                                                                 timeout: timeout, onTerminalAcknowledgement: onTerminalAcknowledgement)
            return response.data.count
        }

        func matches(_ error: any Error) -> Bool {
            switch (self, error) {
            case (.httpStatus, MapHTTPClient.Failure.httpStatus(503, _)), (.routingStatus, MapHTTPClient.Failure.httpStatus(429, _)),
                 (.mime, MapHTTPClient.Failure.unexpectedContentType),
                 (.declaredOversize, MapHTTPClient.Failure.responseTooLarge),
                 (.streamedOversize, MapHTTPClient.Failure.responseTooLarge),
                 (.decompressedOversize, MapHTTPClient.Failure.responseTooLarge),
                 (.crossHostRedirect, MapHTTPClient.Failure.rejectedRedirect),
                 (.schemeRedirect, MapHTTPClient.Failure.rejectedRedirect),
                 (.redirectLoop, MapHTTPClient.Failure.rejectedRedirect):
                true
            case (.deadline, let error as URLError): error.code == .timedOut
            default: false
            }
        }
    }

    // MARK: - Observation

    enum Event: Equatable, Sendable { case acknowledged, released }
    struct Outcome: Sendable {
        let error: (any Error)?
        let byteCount: Int?
        let events: [Event]
    }

    /// Runs one transfer in its own task, optionally cancelling it from several
    /// concurrent tasks, and records the acknowledgement and caller release order.
    /// A short settle period afterwards detects late or duplicate acknowledgements.
    private func observe(_ phase: String, timeout: Duration = .seconds(5), cancelAfter delays: [Duration] = [],
                         cancelFirst: Bool = false,
                         _ operation: @escaping @Sendable (@escaping @Sendable () -> Void) async throws -> Int) async throws -> Outcome {
        let events = Mutex<[Event]>([])
        let acknowledge: @Sendable () -> Void = { events.withLock { $0.append(.acknowledged) } }
        let transfer = Task { () -> Result<Int, any Error> in
            if cancelFirst { withUnsafeCurrentTask { $0?.cancel() } }
            let result: Result<Int, any Error>
            do { result = .success(try await operation(acknowledge)) } catch { result = .failure(error) }
            events.withLock { $0.append(.released) }
            return result
        }
        let cancellers = delays.map { delay in
            Task.detached {
                if delay > .zero { try? await Task.sleep(for: delay) }
                transfer.cancel()
            }
        }
        defer { transfer.cancel() }
        let result = try await bounded(phase, timeout: timeout) { await transfer.value }
        for canceller in cancellers { await canceller.value }
        try await Task.sleep(for: .milliseconds(100))
        let recorded = events.withLock { $0 }
        switch result {
        case .success(let count): return Outcome(error: nil, byteCount: count, events: recorded)
        case .failure(let error): return Outcome(error: error, byteCount: nil, events: recorded)
        }
    }

    private func expectNoRetainedConnections(_ fixture: Fixture, phase: String) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(5))
        var count = -1
        while clock.now < deadline {
            let response = try await MapHTTPClient.fetch(try fixture.controlURL("/connections"), resource: .catalog)
            count = Int(String(decoding: response.data, as: UTF8.self)) ?? -1
            if count == 0 { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        Issue.record("\(phase): \(count) server connection(s) outlived their completed transfers")
    }

    private func bounded<T: Sendable>(_ phase: String, timeout: Duration,
                                     _ operation: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask(operation: operation)
            group.addTask { try await Task.sleep(for: timeout); throw FixtureError.timeout(phase) }
            defer { group.cancelAll() }
            return try #require(await group.next())
        }
    }

    // MARK: - Local HTTP fixture

    enum FixtureError: Error { case timeout(String), startup(String) }

    private func withFixture(_ operation: (Fixture) async throws -> Void) async throws {
        let fixture = try await Fixture()
        do { try await operation(fixture) } catch { await fixture.stop(); throw error }
        await fixture.stop()
    }

    /// Sole owner of a localhost Python subprocess serving keep-alive HTTP/1.1
    /// responses plus a separate control listener that reports open connections.
    final class Fixture: @unchecked Sendable {
        private let process: Process
        private let base: URL
        private let control: URL

        init() async throws {
            let process = Process(), output = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = ["python3", "-u", "-c", Self.script]
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            let handle = output.fileHandleForReading
            defer { try? handle.close() }
            let flags = fcntl(handle.fileDescriptor, F_GETFL)
            guard flags >= 0, fcntl(handle.fileDescriptor, F_SETFL, flags | O_NONBLOCK) == 0 else {
                throw FixtureError.startup("nonblocking pipe")
            }
            try process.run()
            var line = Data()
            let clock = ContinuousClock()
            let deadline = clock.now.advanced(by: .seconds(5))
            while !line.contains(10) {
                var bytes = [UInt8](repeating: 0, count: 256)
                let count = bytes.withUnsafeMutableBytes { read(handle.fileDescriptor, $0.baseAddress, $0.count) }
                if count > 0 { line.append(contentsOf: bytes.prefix(count)) }
                let isClosed = count == 0
                guard !isClosed, clock.now < deadline, line.count < 512 else {
                    await Self.terminate(process)
                    throw FixtureError.startup("readiness: \(String(decoding: line, as: UTF8.self))")
                }
                if count <= 0 { try? await Task.sleep(for: .milliseconds(10)) }
            }
            let parts = String(decoding: line, as: UTF8.self).split(whereSeparator: \.isWhitespace).compactMap { URL(string: String($0)) }
            guard parts.count == 2, parts.allSatisfy({ $0.host == "127.0.0.1" }) else {
                await Self.terminate(process)
                throw FixtureError.startup("readiness URLs")
            }
            self.process = process
            self.base = parts[0]
            self.control = parts[1]
        }

        func url(_ path: String) throws -> URL { (try #require(URL(string: path, relativeTo: base))).absoluteURL }
        func controlURL(_ path: String) throws -> URL { (try #require(URL(string: path, relativeTo: control))).absoluteURL }
        func stop() async { await Self.terminate(process) }

        private static func terminate(_ process: Process) async {
            guard process.isRunning else { return }
            let pid = process.processIdentifier
            kill(pid, SIGTERM)
            let clock = ContinuousClock()
            let start = clock.now
            while process.isRunning && clock.now < start.advanced(by: .seconds(3)) {
                try? await clock.sleep(for: .milliseconds(10))
            }
            guard process.isRunning else { return }
            kill(pid, SIGKILL)
            while process.isRunning && clock.now < start.advanced(by: .seconds(5)) {
                try? await clock.sleep(for: .milliseconds(10))
            }
            if process.isRunning { Issue.record("Invalidation fixture pid \(pid) did not exit") }
        }

        private static let script = #"""
import gzip, http.server, socketserver, threading, time, urllib.parse
lock = threading.Lock()
open_connections = [0]
class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'
    def log_message(self, *args): pass
    def setup(self):
        super().setup()
        with lock: open_connections[0] += 1
    def finish(self):
        try: super().finish()
        finally:
            with lock: open_connections[0] -= 1
    def reply(self, status, mime, body, headers=()):
        self.send_response(status)
        if mime: self.send_header('Content-Type', mime)
        for name, value in headers: self.send_header(name, value)
        self.send_header('Content-Length', str(len(body))); self.end_headers()
        try: self.wfile.write(body)
        except (BrokenPipeError, ConnectionResetError): pass
    def do_GET(self):
        parts = urllib.parse.urlsplit(self.path)
        route, query = parts.path, urllib.parse.parse_qs(parts.query)
        port = self.server.server_port
        if route == '/ok': return self.reply(200, 'application/octet-stream', b'\x08\x00')
        if route == '/empty': return self.reply(200, 'application/octet-stream', b'')
        if route == '/json': return self.reply(200, 'application/json', b'{}')
        if route == '/status': return self.reply(503, 'application/octet-stream', b'')
        if route == '/mime': return self.reply(200, 'text/html', b'<p>')
        if route == '/routing':
            status = int(query.get('status', ['200'])[0])
            return self.reply(status, 'application/json', b'{"code":"Ok"}', [('Retry-After', '30')])
        if route == '/gzip':
            return self.reply(200, 'application/json', gzip.compress(b' ' * (256*1024+1)), [('Content-Encoding', 'gzip')])
        if route in ('/redirect', '/cross-host', '/scheme', '/loop'):
            location = {'/redirect': '/ok', '/loop': '/loop', '/cross-host': 'http://localhost:%s/ok' % port,
                        '/scheme': 'https://127.0.0.1:%s/ok' % port}[route]
            return self.reply(302, None, b'', [('Location', location)])
        if route == '/oversize-header':
            self.send_response(200); self.send_header('Content-Type', 'application/octet-stream')
            self.send_header('Content-Length', str(16*1024*1024+1)); self.end_headers()
            self.close_connection = True; return
        if route == '/oversize-stream':
            self.send_response(200); self.send_header('Content-Type', 'application/octet-stream')
            self.send_header('Connection', 'close'); self.end_headers(); self.close_connection = True
            try:
                for _ in range(257): self.wfile.write(b'\0' * 65536); self.wfile.flush()
            except (BrokenPipeError, ConnectionResetError): pass
            return
        if route == '/slow':
            self.send_response(200); self.send_header('Content-Type', 'application/octet-stream')
            self.send_header('Content-Length', '1'); self.end_headers(); time.sleep(3)
            try: self.wfile.write(b'x')
            except (BrokenPipeError, ConnectionResetError): pass
            return
        self.reply(404, 'text/plain', b'')
class Control(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args): pass
    def do_GET(self):
        with lock: body = str(open_connections[0]).encode()
        self.send_response(200); self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(body))); self.end_headers(); self.wfile.write(body)
class Server(http.server.ThreadingHTTPServer):
    daemon_threads = True
    def server_bind(self):
        socketserver.TCPServer.server_bind(self)
        self.server_name, self.server_port = self.server_address[:2]
main = Server(('127.0.0.1', 0), Handler)
control = Server(('127.0.0.1', 0), Control)
threading.Thread(target=control.serve_forever, daemon=True).start()
print('http://127.0.0.1:%s/ http://127.0.0.1:%s/' % (main.server_port, control.server_port), flush=True)
main.serve_forever()
"""#
    }
}
