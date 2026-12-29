@testable import Chio
@testable import ChioMaps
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
/// `Docs/Decisions/OnlineMaps.md`. For transfers that start, the suite observes
/// that each one acknowledges once and then releases its caller once: the
/// fixture's success cases, ten rejection cases (HTTP status, routing status,
/// MIME, declared, streamed and decompressed size, cross-host, scheme and
/// looping redirects, and deadline) and in-flight cancellation. Cancellation
/// before start releases the caller once and may skip the acknowledgement.
/// The invalid-response path is not exercised. Fixture connections eventually
/// retire, but the suite cannot observe URLSession invalidation itself: a
/// retired connection does not show that any session was invalidated, once or
/// at all.
struct MapHTTPClientInvalidationSpecTests {
    @Test("Success paths acknowledge exactly once before releasing the caller")
    func successPathsAcknowledgeOnceBeforeRelease() async throws {
        try await withFixture { fixture in
            for (path, resource, bytes) in [("/ok", MapHTTPClient.Resource.tile, 2), ("/empty", .tile, 0),
                                            ("/redirect", .tile, 2), ("/json", .catalog, 2)] {
                let outcome = try await observe("success \(path)", fixture) { requestID, acknowledge in
                    try await MapHTTPClient.fetch(try fixture.url(path, requestID: requestID), resource: resource,
                                                  onTerminalAcknowledgement: acknowledge).data.count
                }
                #expect(outcome.error == nil, "\(path)")
                #expect(outcome.byteCount == bytes, "\(path)")
                #expect(outcome.fixtureObservedRequest, "\(path)")
                #expect(outcome.events == [.acknowledged, .released], "\(path)")
            }
            for status in [200, 400] {
                let outcome = try await observe("routing \(status)", fixture) { requestID, acknowledge in
                    try await MapHTTPClient.fetchResponse(try fixture.url("/routing?status=\(status)", requestID: requestID),
                        resource: .routing, userAgent: "Chio Spec Tests", timeout: 5, onTerminalAcknowledgement: acknowledge).data.count
                }
                #expect(outcome.error == nil)
                #expect(outcome.fixtureObservedRequest)
                #expect(outcome.events == [.acknowledged, .released])
            }
        }
    }

    @Test("Each fixture rejection case acknowledges once, then releases the caller once with its specified error",
          arguments: Rejection.allCases)
    func rejectionAcknowledgesOnceBeforeRelease(_ rejection: Rejection) async throws {
        try await withFixture { fixture in
            let outcome = try await observe("reject \(rejection)", fixture) { requestID, acknowledge in
                try await rejection.fetch(fixture, requestID: requestID, onTerminalAcknowledgement: acknowledge)
            }
            let error = try #require(outcome.error, "\(rejection) was admitted")
            #expect(rejection.matches(error), "\(rejection) threw \(error)")
            #expect(outcome.fixtureObservedRequest)
            #expect(outcome.events == [.acknowledged, .released])
        }
    }

    /// The fixture withholds the response body and the transport deadline is far
    /// beyond the bounded cancellation phase, so only cancellation can settle the
    /// transfer first. Later concurrent cancellations are stress: the first may
    /// already have settled the transfer.
    @Test("Cancelling an in-flight request whose response is withheld acknowledges once before releasing the caller")
    func observedInFlightCancellation() async throws {
        try await withFixture { fixture in
            let outcome = try await observe("observed in-flight cancellation", fixture,
                                            cancellation: .afterFixtureObservesRequest(cancellers: 8, withheldResponse: true)) {
                requestID, acknowledge in
                try await MapHTTPClient.fetch(try fixture.url("/hold", requestID: requestID), resource: .tile,
                                              timeout: Self.heldTransportTimeout,
                                              onTerminalAcknowledgement: acknowledge).data.count
            }
            #expect(outcome.isCancellationGatedOnObservedRequest)
            #expect(outcome.isFirstCancellationWhilePending)
            #expect(outcome.error is CancellationError, "\(String(describing: outcome.error))")
            #expect(outcome.events == [.acknowledged, .released])
        }
    }

    /// The fixture withholds each rejection response before sending any of it, and
    /// the transport deadline is far beyond the bounded cancellation phase. The
    /// first cancellation is issued while the fixture holds the response and the
    /// caller has no terminal event, so only cancellation can settle the transfer.
    /// The rejection response is sent afterwards; this does not show a rejection
    /// handler taking part. Later concurrent cancellations are stress.
    @Test("Cancellation while each rejection response is withheld acknowledges once, then releases the caller with CancellationError",
          arguments: Rejection.responseDriven)
    func cancellationWhileRejectionResponseWithheld(_ rejection: Rejection) async throws {
        try await withFixture { fixture in
            for round in 0..<4 {
                let outcome = try await observe("\(rejection) withheld round \(round)", fixture,
                                                cancellation: .afterFixtureObservesRequest(cancellers: 8, withheldResponse: true)) {
                    requestID, acknowledge in
                    try await rejection.fetch(fixture, requestID: requestID, isResponseHeld: true,
                                              onTerminalAcknowledgement: acknowledge)
                }
                let error = try #require(outcome.error, "\(rejection) was admitted")
                #expect(outcome.isCancellationGatedOnObservedRequest, "\(rejection) round \(round)")
                #expect(outcome.isFirstCancellationWhilePending, "\(rejection) round \(round)")
                #expect(error is CancellationError, "\(rejection) threw \(error)")
                #expect(outcome.events == [.acknowledged, .released], "\(rejection) round \(round): \(outcome.events)")
            }
        }
    }

    /// Supplementary stress. Cancellation starts after the fixture observes the
    /// request, but the rejection may already have released the caller, so this
    /// does not establish that cancellation overlapped the rejection.
    @Test("Supplementary: repeated cancellation after the fixture observes each rejection request acknowledges once",
          arguments: Rejection.allCases)
    func observedCancellationRacingRejection(_ rejection: Rejection) async throws {
        try await withFixture { fixture in
            for round in 0..<4 {
                let outcome = try await observe("\(rejection) round \(round)", fixture,
                                                cancellation: .afterFixtureObservesRequest(cancellers: 8)) { requestID, acknowledge in
                    try await rejection.fetch(fixture, requestID: requestID, onTerminalAcknowledgement: acknowledge)
                }
                let error = try #require(outcome.error, "\(rejection) was admitted")
                #expect(outcome.isCancellationGatedOnObservedRequest, "\(rejection) round \(round)")
                #expect(rejection.matches(error) || error is CancellationError, "\(rejection) threw \(error)")
                #expect(outcome.events == [.acknowledged, .released], "\(rejection) round \(round): \(outcome.events)")
            }
        }
    }

    @Test("A task cancelled before its transfer starts is released once and acknowledged at most once")
    func cancellationBeforeStart() async throws {
        try await withFixture { fixture in
            let outcome = try await observe("cancel before start", fixture, cancellation: .beforeStart) { requestID, acknowledge in
                try await MapHTTPClient.fetch(try fixture.url("/ok", requestID: requestID), resource: .tile,
                                              onTerminalAcknowledgement: acknowledge).data.count
            }
            #expect(outcome.error is CancellationError)
            let isAcknowledgedOnce = outcome.events == [.acknowledged, .released]
            let isUnobservedAndUnacknowledged = !outcome.fixtureObservedRequest && outcome.events == [.released]
            #expect(isAcknowledgedOnce || isUnobservedAndUnacknowledged, "\(outcome.events)")
        }
    }

    /// Supplementary timer-based stress. Timers do not establish that a request
    /// started, so only requests the fixture observed must show an acknowledgement;
    /// the gated tests above carry the exactly-once evidence for started requests.
    @Test("Supplementary stress: concurrent rejections racing timed cancellation each complete exactly once")
    func timedCancellationStress() async throws {
        try await withFixture { fixture in
            let cases = Rejection.allCases
            for batch in 0..<8 {
                let outcomes = try await withThrowingTaskGroup(of: (Rejection, Outcome).self) { group in
                    for slot in 0..<8 {
                        let rejection = cases[(batch * 8 + slot) % cases.count]
                        let delays = (0..<3).map { Duration.milliseconds((batch * 11 + slot * 7 + $0 * 13) % 60) }
                        group.addTask {
                            (rejection, try await self.observe("stress \(rejection)", fixture, timeout: .seconds(10),
                                                               cancellation: .timed(delays)) { requestID, acknowledge in
                                try await rejection.fetch(fixture, requestID: requestID, onTerminalAcknowledgement: acknowledge)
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
                    let isUnobservedCancellation = error is CancellationError && !outcome.fixtureObservedRequest
                        && outcome.events == [.released]
                    #expect(isAcknowledgedOnce || isUnobservedCancellation, "\(rejection): \(outcome.events)")
                }
            }
            try await expectNoRetainedConnections(fixture, phase: "after stress")
        }
    }

    /// Connection-retirement check. The fixture keeps HTTP/1.1 connections alive
    /// and counts the ones still open. A zero count shows only that every fixture
    /// connection retired after its transfer completed. Connections can also close
    /// through task cancellation or transport behaviour, so this cannot show that
    /// any session was invalidated, once or at all.
    @Test("Connection retirement: no fixture connection remains open after transfers complete")
    func connectionRetirementAfterTransfers() async throws {
        try await withFixture { fixture in
            try await expectNoRetainedConnections(fixture, phase: "baseline")
            for _ in 0..<6 {
                let outcome = try await observe("keep-alive success", fixture) { requestID, acknowledge in
                    try await MapHTTPClient.fetch(try fixture.url("/ok", requestID: requestID), resource: .tile,
                                                  onTerminalAcknowledgement: acknowledge).data.count
                }
                #expect(outcome.events == [.acknowledged, .released])
            }
            try await expectNoRetainedConnections(fixture, phase: "after successes")
            for rejection in Rejection.allCases {
                _ = try await observe("keep-alive \(rejection)", fixture) { requestID, acknowledge in
                    try await rejection.fetch(fixture, requestID: requestID, onTerminalAcknowledgement: acknowledge)
                }
            }
            try await expectNoRetainedConnections(fixture, phase: "after rejections")
        }
    }

    // MARK: - Self-tests for the completion wait

    @Test("The completion wait reports a caller that ignores cancellation and never settles within its bound")
    func completionWaitReportsNonSettlingOperation() async throws {
        let latch = Latch()
        defer { latch.open() }
        let clock = ContinuousClock()
        let start = clock.now
        await #expect(throws: FixtureError.timeout("never settles")) {
            try await Self.settle("never settles", timeout: .milliseconds(300)) { await latch.wait(); return 0 }
        }
        let elapsed = start.duration(to: clock.now)
        #expect(elapsed >= .milliseconds(300) && elapsed < .seconds(2), "\(elapsed)")
    }

    @Test("A transfer observation that never settles fails within its bound and still reaches fixture cleanup")
    func observationReportsNonSettlingTransfer() async throws {
        let latch = Latch()
        defer { latch.open() }
        let owned = Mutex<Fixture?>(nil)
        let clock = ContinuousClock()
        let start = clock.now
        await #expect(throws: FixtureError.timeout("never settles")) {
            try await withFixture { fixture in
                owned.withLock { $0 = fixture }
                _ = try await observe("never settles", fixture, timeout: .milliseconds(300)) { _, _ in
                    await latch.wait()
                    return 0
                }
            }
        }
        let elapsed = start.duration(to: clock.now)
        #expect(elapsed >= .milliseconds(300) && elapsed < .seconds(5), "\(elapsed)")
        #expect(owned.withLock { $0?.isRunning } == false)
    }

    @Test("A control read that never settles fails within its bound and still reaches fixture cleanup")
    func controlReadReportsNonSettlingResponse() async throws {
        let owned = Mutex<Fixture?>(nil)
        let clock = ContinuousClock()
        let start = clock.now
        await #expect(throws: FixtureError.timeout("control /stall")) {
            try await withFixture { fixture in
                owned.withLock { $0 = fixture }
                _ = try await fixture.controlText("/stall", timeout: .milliseconds(300))
            }
        }
        let elapsed = start.duration(to: clock.now)
        #expect(elapsed >= .milliseconds(300) && elapsed < .seconds(5), "\(elapsed)")
        #expect(owned.withLock { $0?.isRunning } == false)
    }

    // MARK: - Rejection paths named by the specification

    enum Rejection: String, CaseIterable, CustomStringConvertible, Sendable {
        case httpStatus, routingStatus, mime, declaredOversize, streamedOversize, decompressedOversize
        case crossHostRedirect, schemeRedirect, redirectLoop, deadline
        var description: String { rawValue }
        /// Paths settled by the server's response. The deadline path is excluded:
        /// the client deadline runs independently of a withheld response.
        static let responseDriven = allCases.filter { $0 != .deadline }

        func fetch(_ fixture: Fixture, requestID: String, isResponseHeld: Bool = false,
                   onTerminalAcknowledgement: @escaping @Sendable () -> Void) async throws -> Int {
            let transportTimeout: TimeInterval = isResponseHeld ? MapHTTPClientInvalidationSpecTests.heldTransportTimeout : 5
            let (path, resource, timeout): (String, MapHTTPClient.Resource, TimeInterval) = switch self {
            case .httpStatus: ("/status", .tile, transportTimeout)
            case .routingStatus: ("/routing?status=429", .routing, transportTimeout)
            case .mime: ("/mime", .tile, transportTimeout)
            case .declaredOversize: ("/oversize-header", .tile, transportTimeout)
            case .streamedOversize: ("/oversize-stream", .tile, transportTimeout)
            case .decompressedOversize: ("/gzip", .catalog, transportTimeout)
            case .crossHostRedirect: ("/cross-host", .tile, transportTimeout)
            case .schemeRedirect: ("/scheme", .tile, transportTimeout)
            case .redirectLoop: ("/loop", .tile, transportTimeout)
            case .deadline: ("/slow", .tile, 0.3)
            }
            let response = try await MapHTTPClient.fetchResponse(try fixture.url(path, requestID: requestID, isResponseHeld: isResponseHeld),
                                                                 resource: resource,
                                                                 userAgent: "Chio Spec Tests", timeout: timeout,
                                                                 onTerminalAcknowledgement: onTerminalAcknowledgement)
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

    /// Transport deadline for every held-response case. It is far beyond the
    /// two-second bound on the first cancellation and the fixture's five-second
    /// hold, so with the response withheld only cancellation can settle first.
    static let heldTransportTimeout: TimeInterval = 15
    /// Bound on reaching the first cancellation of a held-response case.
    static let heldCancellationGate: Duration = .seconds(2)

    enum Event: Equatable, Sendable { case acknowledged, released }

    enum Cancellation: Sendable {
        case none
        /// The transfer's task is cancelled before it calls the client.
        case beforeStart
        /// Supplementary timer races; they do not establish that a request started.
        case timed([Duration])
        /// Cancellations start only once the fixture reports the request. With
        /// `withheldResponse`, the first cancellation waits until the fixture holds
        /// the response, the remaining ones follow concurrently, and the response
        /// is then released.
        case afterFixtureObservesRequest(cancellers: Int, withheldResponse: Bool = false)
    }

    struct Outcome: Sendable {
        let error: (any Error)?
        let byteCount: Int?
        let events: [Event]
        /// The fixture recorded this transfer's request by the end of observation.
        let fixtureObservedRequest: Bool
        /// Cancellation began only after the fixture had reported the request.
        let isCancellationGatedOnObservedRequest: Bool
        /// The fixture held the response both before and after the first `cancel()`
        /// call, and no acknowledgement or release was recorded just before it.
        let isFirstCancellationWhilePending: Bool
    }

    private struct CancellationRecord: Sendable {
        var isGatedOnObservedRequest = false
        var isFirstWhilePending = false
        /// Why a held-response gate was missed before the first `cancel()`.
        var gateMiss: String?
    }

    /// Runs one transfer in its own task, applies the requested cancellation, and
    /// records the acknowledgement and caller release order. Completion is awaited
    /// through `settle`, so a transfer that never settles fails the test within
    /// `timeout` instead of hanging it. A short settle period afterwards detects
    /// late or duplicate acknowledgements.
    private func observe(_ phase: String, _ fixture: Fixture, timeout: Duration = .seconds(5),
                         cancellation: Cancellation = .none,
                         _ operation: @escaping @Sendable (String, @escaping @Sendable () -> Void) async throws -> Int) async throws -> Outcome {
        let requestID = UUID().uuidString
        let events = Mutex<[Event]>([])
        let acknowledge: @Sendable () -> Void = { events.withLock { $0.append(.acknowledged) } }
        let transfer = Task { () -> Result<Int, any Error> in
            if case .beforeStart = cancellation { withUnsafeCurrentTask { $0?.cancel() } }
            let result: Result<Int, any Error>
            do { result = .success(try await operation(requestID, acknowledge)) } catch { result = .failure(error) }
            events.withLock { $0.append(.released) }
            return result
        }
        defer { transfer.cancel() }
        let canceller = Task.detached { () -> CancellationRecord in
            switch cancellation {
            case .none, .beforeStart:
                return CancellationRecord()
            case .timed(let delays):
                await withTaskGroup(of: Void.self) { group in
                    for delay in delays {
                        group.addTask {
                            if delay > .zero { try? await Task.sleep(for: delay) }
                            transfer.cancel()
                        }
                    }
                }
                return CancellationRecord()
            case .afterFixtureObservesRequest(let cancellers, let withheldResponse):
                // One monotonic deadline covers observing both the arrival and the
                // hold, well inside `heldTransportTimeout` and the fixture's hold.
                let clock = ContinuousClock()
                let gateDeadline = clock.now.advanced(by: withheldResponse ? Self.heldCancellationGate : timeout)
                let isObserved = await fixture.waitForRequest(requestID, until: gateDeadline)
                let isHeldBefore = withheldResponse && isObserved
                    ? await fixture.waitForHeldResponse(requestID, until: gateDeadline) : false
                let isPendingBefore = events.withLock { $0.isEmpty }
                if withheldResponse {
                    let isWithinGate = clock.now < gateDeadline
                    guard isObserved, isHeldBefore, isPendingBefore, isWithinGate else {
                        // Bail before the first evidential cancel; cancel only to clean up.
                        transfer.cancel()
                        try? await fixture.releaseHold(requestID)
                        return CancellationRecord(gateMiss: "observed \(isObserved), held \(isHeldBefore), "
                            + "pending \(isPendingBefore), within gate \(isWithinGate)")
                    }
                }
                transfer.cancel()
                // The hold ends only on release or after five seconds, so holding
                // before and after the call means no response reached the client.
                let isHeldAfter = withheldResponse ? ((try? await fixture.isHoldingResponse(requestID)) ?? false) : false
                await withTaskGroup(of: Void.self) { group in
                    for _ in 1..<max(cancellers, 1) { group.addTask { transfer.cancel() } }
                }
                if withheldResponse { try? await fixture.releaseHold(requestID) }
                return CancellationRecord(isGatedOnObservedRequest: isObserved,
                                          isFirstWhilePending: isHeldBefore && isPendingBefore && isHeldAfter)
            }
        }
        defer { canceller.cancel() }
        let result = try await Self.settle(phase, timeout: timeout) { await transfer.value }
        let record = try await Self.settle("\(phase) cancellation", timeout: timeout) { await canceller.value }
        if let gateMiss = record.gateMiss { throw FixtureError.gateMissed("\(phase): \(gateMiss)") }
        try await Task.sleep(for: .milliseconds(100))
        let recorded = events.withLock { $0 }
        let isObserved = try await fixture.hasObservedRequest(requestID)
        switch result {
        case .success(let count):
            return Outcome(error: nil, byteCount: count, events: recorded,
                           fixtureObservedRequest: isObserved,
                           isCancellationGatedOnObservedRequest: record.isGatedOnObservedRequest,
                           isFirstCancellationWhilePending: record.isFirstWhilePending)
        case .failure(let error):
            return Outcome(error: error, byteCount: nil, events: recorded,
                           fixtureObservedRequest: isObserved,
                           isCancellationGatedOnObservedRequest: record.isGatedOnObservedRequest,
                           isFirstCancellationWhilePending: record.isFirstWhilePending)
        }
    }

    /// Waits for `operation` or `timeout`, whichever comes first. The operation
    /// runs in an unstructured task that this wait never joins, so an operation
    /// that ignores cancellation and never settles cannot hold the caller past
    /// the deadline.
    static func settle<T: Sendable>(_ phase: String, timeout: Duration,
                                     _ operation: @escaping @Sendable () async -> T) async throws -> T {
        let waiter = Mutex<CheckedContinuation<T?, Never>?>(nil)
        let timer = Mutex<Task<Void, Never>?>(nil)
        let resume: @Sendable (T?) -> Void = { value in waiter.withLock { $0.take() }?.resume(returning: value) }
        let value = await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
            waiter.withLock { $0 = continuation }
            Task { resume(await operation()) }
            timer.withLock { $0 = Task { try? await Task.sleep(for: timeout); resume(nil) } }
        }
        timer.withLock { $0?.cancel() }
        guard let value else { throw FixtureError.timeout(phase) }
        return value
    }

    private func expectNoRetainedConnections(_ fixture: Fixture, phase: String) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(5))
        var count = -1
        while clock.now < deadline {
            count = try await fixture.openConnections()
            if count == 0 { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        Issue.record("\(phase): \(count) server connection(s) outlived their completed transfers")
    }

    /// A wait that ignores task cancellation until explicitly opened.
    final class Latch: Sendable {
        private let state = Mutex<(isOpen: Bool, waiters: [CheckedContinuation<Void, Never>])>((false, []))
        func wait() async {
            await withCheckedContinuation { continuation in
                let isOpen = state.withLock { state in
                    if !state.isOpen { state.waiters.append(continuation) }
                    return state.isOpen
                }
                if isOpen { continuation.resume() }
            }
        }
        func open() {
            let waiters = state.withLock { state in
                state.isOpen = true
                defer { state.waiters = [] }
                return state.waiters
            }
            for waiter in waiters { waiter.resume() }
        }
    }

    // MARK: - Local HTTP fixture

    enum FixtureError: Error, Equatable { case timeout(String), startup(String), gateMissed(String) }

    private func withFixture(_ operation: (Fixture) async throws -> Void) async throws {
        let fixture = try await Fixture()
        do { try await operation(fixture) } catch { await fixture.stop(); throw error }
        await fixture.stop()
    }

    /// Sole owner of a localhost Python subprocess serving keep-alive HTTP/1.1
    /// responses. A separate control listener reports open connections and the
    /// request IDs the server has received, and releases held responses. Control
    /// reads use a test-owned URLSession, never the client under test, and each
    /// read is bounded by `settle` so a stalled control read cannot block cleanup.
    final class Fixture: @unchecked Sendable {
        private let process: Process
        private let base: URL
        private let control: URL
        private let controlSession = URLSession(configuration: .ephemeral)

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
        /// Tags a request so the fixture can report whether it arrived. A held
        /// request waits at the fixture, before any response, until released.
        func url(_ path: String, requestID: String, isResponseHeld: Bool = false) throws -> URL {
            try url(path + (path.contains("?") ? "&" : "?") + "id=" + requestID + (isResponseHeld ? "&hold=1" : ""))
        }
        var isRunning: Bool { process.isRunning }
        func stop() async {
            controlSession.invalidateAndCancel()
            await Self.terminate(process)
        }

        func openConnections() async throws -> Int {
            Int(try await controlText("/connections")) ?? -1
        }
        func hasObservedRequest(_ requestID: String, timeout: Duration = .seconds(2)) async throws -> Bool {
            try await controlText("/arrived?id=\(requestID)", timeout: timeout) == "true"
        }
        func releaseHold(_ requestID: String) async throws {
            _ = try await controlText("/release?id=\(requestID)")
        }
        /// Whether the fixture is currently withholding this request's response.
        func isHoldingResponse(_ requestID: String, timeout: Duration = .seconds(2)) async throws -> Bool {
            try await controlText("/held?id=\(requestID)", timeout: timeout) == "true"
        }
        /// Polls until the fixture is withholding the response or `deadline` passes.
        func waitForHeldResponse(_ requestID: String, until deadline: ContinuousClock.Instant) async -> Bool {
            await poll(until: deadline) { try await self.isHoldingResponse(requestID, timeout: $0) }
        }
        /// Polls until the fixture reports the request or `deadline` passes.
        func waitForRequest(_ requestID: String, until deadline: ContinuousClock.Instant) async -> Bool {
            await poll(until: deadline) { try await self.hasObservedRequest(requestID, timeout: $0) }
        }
        /// Each control read gets only the remaining budget, and a positive read
        /// that completes after `deadline` does not count.
        private func poll(until deadline: ContinuousClock.Instant,
                          _ read: @escaping @Sendable (Duration) async throws -> Bool) async -> Bool {
            let clock = ContinuousClock()
            while !Task.isCancelled {
                let remaining = clock.now.duration(to: deadline)
                guard remaining > .zero else { return false }
                let isPositive = (try? await read(remaining)) == true
                if isPositive { return clock.now < deadline }
                try? await Task.sleep(for: .milliseconds(5))
            }
            return false
        }
        func controlText(_ path: String, timeout: Duration = .seconds(2)) async throws -> String {
            let url = (try #require(URL(string: path, relativeTo: control))).absoluteURL
            let session = controlSession
            let result = try await MapHTTPClientInvalidationSpecTests.settle("control \(path)", timeout: timeout) {
                () -> Result<Data, any Error> in
                do { return .success(try await session.data(from: url).0) } catch { return .failure(error) }
            }
            return String(decoding: try result.get(), as: UTF8.self)
        }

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
arrivals = set()
holds = {}
waiting = set()
def hold_for(rid):
    with lock: return holds.setdefault(rid, threading.Event())
def hold(rid):
    gate = hold_for(rid)
    with lock: waiting.add(rid)
    try: gate.wait(5)
    finally:
        with lock: waiting.discard(rid)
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
        rid = query.get('id', [None])[0]
        if rid:
            with lock: arrivals.add(rid)
        if 'hold' in query: hold(rid)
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
        if route in ('/slow', '/hold'):
            self.send_response(200); self.send_header('Content-Type', 'application/octet-stream')
            self.send_header('Content-Length', '1'); self.end_headers()
            if route == '/slow': time.sleep(3)
            else: hold(rid)
            try: self.wfile.write(b'x')
            except (BrokenPipeError, ConnectionResetError): pass
            return
        self.reply(404, 'text/plain', b'')
class Control(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args): pass
    def do_GET(self):
        parts = urllib.parse.urlsplit(self.path)
        rid = urllib.parse.parse_qs(parts.query).get('id', [''])[0]
        if parts.path == '/release': hold_for(rid).set()
        if parts.path == '/stall': time.sleep(30)
        with lock:
            if parts.path == '/connections': body = str(open_connections[0])
            elif parts.path == '/arrived': body = 'true' if rid in arrivals else 'false'
            elif parts.path == '/held': body = 'true' if rid in waiting else 'false'
            else: body = 'true'
        body = body.encode()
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
