#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif
import Foundation

@main
@MainActor
enum ChioPerf {
    static func main() async {
        do { try await run() }
        catch {
            FileHandle.standardError.write(Data("ChioPerf: \(error)\n".utf8))
            exit(EXIT_FAILURE)
        }
    }

    private static func run() async throws {
        #if CHIO_PERF_RELEASE
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments == ["--help"] {
            print(PerfError.invalidArguments.description)
            return
        }
        let options = try PerfOptions(arguments)
        let build = try readBuild()
        let baseline = try options.baseline.map { try readBaseline($0) }
        let environment = try captureEnvironment()
        if environment.loadWarning {
            print("Warning: one-minute load exceeds 1.5 per logical core.")
        }
        let began = ContinuousClock.now
        let fixtureDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("chio-perf-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fixtureDirectory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: fixtureDirectory) }
        let catalog = try PerfCatalog(directory: fixtureDirectory)
        let selected = catalog.scenarios.filter { $0.workload.id.hasPrefix(options.prefix) }
        let skipped = catalog.skipped(matching: options.prefix)
        guard !selected.isEmpty || !skipped.isEmpty else {
            throw PerfError.unknownScenario(options.prefix)
        }
        var measurements: [PerfMeasurement] = []
        var failures: [PerfFailure] = []
        for scenario in selected {
            FileHandle.standardError.write(Data("Measuring \(scenario.workload.id)\n".utf8))
            do { measurements.append(try await scenario.measure(runs: options.runs, fingerprint: build.workloadFingerprint)) }
            catch {
                let reason = String(describing: error)
                FileHandle.standardError.write(Data("\(reason)\n".utf8))
                failures.append(PerfFailure(scenario: scenario.workload.id, reason: reason))
            }
        }
        // The report is written even when the comparison fails, so the measurements are kept.
        let comparisonResult = baseline.map { baseline in
            Result { try PerfComparison(baseline: baseline, current: measurements, measuredRuns: options.runs) }
        }
        let report = PerfReport(
            schema: PerfReport.currentSchema, build: build, environment: environment, measuredRuns: options.runs,
            elapsedSeconds: began.duration(to: .now).milliseconds / 1000,
            skipped: skipped, failures: failures, scenarios: measurements,
            comparison: comparisonResult.flatMap { try? $0.get() }
        )
        try writeReport(report, to: options.output)
        // A failed scenario can also leave nothing to compare, so report it first.
        if !failures.isEmpty { throw PerfError.scenarioFailures(failures.count) }
        if case .failure(let error) = comparisonResult { throw error }
        #else
        throw PerfError.releaseRequired
        #endif
    }

    private static func readBuild() throws -> PerfBuild {
        #if CHIO_PERF_STAMPED
        guard let data = Data(base64Encoded: PerfBuildStamp.base64) else {
            throw PerfError.invalidBuildProvenance
        }
        return try JSONDecoder().decode(PerfBuild.self, from: data)
        #else
        throw PerfError.missingBuildProvenance
        #endif
    }

    private static func readBaseline(_ url: URL) throws -> PerfReport {
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        let header = try decoder.decode(ReportSchema.self, from: data)
        guard header.schema == PerfReport.currentSchema else { throw PerfError.invalidBaseline }
        let baseline = try decoder.decode(PerfReport.self, from: data)
        let ids = baseline.scenarios.map(\.workload.id)
        guard Set(ids).count == ids.count else {
            throw PerfError.invalidBaseline
        }
        return baseline
    }

    private static func captureEnvironment() throws -> PerfEnvironment {
        #if canImport(Darwin)
        var modelBytes = [UInt8](repeating: 0, count: 256)
        var modelLength = modelBytes.count
        guard sysctlbyname("hw.model", &modelBytes, &modelLength, nil, 0) == 0 else {
            throw EnvironmentError.machineModelUnavailable
        }
        let model = String(decoding: modelBytes.prefix { $0 != 0 }, as: UTF8.self)
        let os = try command("/usr/bin/sw_vers", ["-productVersion"])
        #else
        let modelPath = URL(fileURLWithPath: "/sys/devices/virtual/dmi/id/product_name")
        let model = (try? String(contentsOf: modelPath, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "Unavailable"
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        #endif
        let cores = ProcessInfo.processInfo.activeProcessorCount
        var load = Array(repeating: 0.0, count: 3)
        guard getloadavg(&load, 3) == 3 else { throw EnvironmentError.loadUnavailable }
        return PerfEnvironment(
            machineModel: model, osVersion: os, logicalCores: cores,
            loadAverage: load, loadWarning: load[0] > 1.5 * Double(cores)
        )
    }

    private static func command(_ path: String, _ arguments: [String]) throws -> String {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw EnvironmentError.commandFailed(path, arguments) }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private enum EnvironmentError: Error {
    case machineModelUnavailable
    case loadUnavailable
    case commandFailed(String, [String])
}

private struct ReportSchema: Decodable {
    let schema: Int
}

private struct PerfOptions {
    let output: URL
    let runs: Int
    let prefix: String
    let baseline: URL?

    init(_ arguments: [String]) throws {
        var options: [String: String] = [:]
        for index in stride(from: 0, to: arguments.count, by: 2) {
            let key = arguments[index]
            guard ["--output", "--runs", "--scenario", "--compare"].contains(key),
                  index + 1 < arguments.count, options[key] == nil else { throw PerfError.invalidArguments }
            options[key] = arguments[index + 1]
        }
        guard let output = options["--output"], output.hasSuffix(".json"),
              let runs = Int(options["--runs"] ?? "7"), (1...1000).contains(runs) else {
            throw PerfError.invalidArguments
        }
        self.output = URL(fileURLWithPath: output)
        self.runs = runs
        prefix = options["--scenario"] ?? ""
        baseline = options["--compare"].map { URL(fileURLWithPath: $0) }
    }
}
