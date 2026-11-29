import Foundation

func writeReport(_ report: PerfReport, to output: URL) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let json = try encoder.encode(report)
    let markdown = Data(summary(report).utf8)
    try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
    try json.write(to: output, options: .atomic)
    try markdown.write(to: output.deletingPathExtension().appendingPathExtension("md"), options: .atomic)
}

private func summary(_ report: PerfReport) -> String {
    let environment = report.environment
    var lines = [
        "# Chio performance", "",
        "Revision `\(environment.revision)` with SwiftTUI `\(environment.swiftTUIRevision)`.",
        "\(environment.machineModel), macOS \(environment.osVersion), \(environment.logicalCores) logical cores.",
        "Load averages over 1, 5 and 15 minutes: \(environment.loadAverage.map(format).joined(separator: ", ")).",
        environment.swiftVersion.components(separatedBy: .newlines).joined(separator: " · "),
        "One warm-up and \(report.measuredRuns) measured runs per scenario. Elapsed \(format(report.elapsedSeconds)) s.",
    ]
    if environment.loadWarning { lines.append("**High load** (over 1.5 per core).") }
    lines += [
        "", "Latency columns show median / p95 in milliseconds. Cost is the largest median among initial, ready and interaction.",
        "", "| Scenario | Cost | Initial | Ready | Interaction | Frame step | Interaction frames | Findings |",
        "| --- | ---: | ---: | ---: | ---: | ---: | ---: | --- |",
    ]
    for result in report.scenarios.sorted(by: costlier) {
        let frames = Set(result.interactionFrames).sorted().map(String.init).joined(separator: ", ")
        lines.append("| \(result.workload.id) | \(format(result.cost)) | \(pair(result.firstFrame)) | \(pair(result.ready)) | "
            + "\(pair(result.interaction)) | \(pair(result.renderedFrameStep)) | \(frames) | \(result.flags.joined(separator: ", ")) |")
    }
    if !report.skipped.isEmpty {
        lines += ["", "## Skipped scenarios", ""]
        lines += report.skipped.map { "- \($0.component): \($0.reason)" }
    }
    if !report.failures.isEmpty {
        lines += ["", "## Failed scenarios", ""]
        lines += report.failures.map { "- \($0.reason)" }
    }
    if let comparison = report.comparison {
        lines += ["", "## Comparison", "", "Baseline revision `\(comparison.baselineRevision)`.", ""]
        lines += comparison.findings.isEmpty ? ["No median regressions above 20% or frame-count changes."] :
            comparison.findings.map { "- \($0)" }
    }
    return lines.joined(separator: "\n") + "\n"
}

private func costlier(_ first: PerfMeasurement, _ second: PerfMeasurement) -> Bool {
    if first.cost == second.cost { return first.workload.id < second.workload.id }
    return first.cost > second.cost
}

private func pair(_ value: Latency?) -> String {
    guard let value else { return "—" }
    return "\(format(value.medianMS)) / \(format(value.p95MS))"
}

private func format(_ value: Double) -> String {
    String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), value)
}
