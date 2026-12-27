import Foundation

/// Timing samples for one task, surfaced in the floating bar's latency HUD.
struct LatencySnapshot: Equatable, Sendable {
    var providerName: String = ""
    var model: String = ""
    var steps: Int = 0
    /// Time from pressing Run until the first streamed text token.
    var firstTokenMs: Int?
    /// Latency of the most recent model request from step start to first token.
    var lastFirstTokenMs: Int?
    /// Total time of the most recent completed step.
    var lastStepMs: Int?
    /// Duration of the most recent tool call.
    var lastToolMs: Int?
    /// Total run duration (live until finished).
    var totalMs: Int?

    var summary: String {
        var parts: [String] = []
        if let lastFirstTokenMs { parts.append("first token \(lastFirstTokenMs) ms") }
        if let lastStepMs { parts.append("step \(Self.seconds(lastStepMs))") }
        if let lastToolMs { parts.append("tool \(lastToolMs) ms") }
        if let totalMs { parts.append("total \(Self.seconds(totalMs))") }
        return parts.joined(separator: " · ")
    }

    static func seconds(_ ms: Int) -> String {
        if ms < 1000 { return "\(ms) ms" }
        return String(format: "%.2f s", Double(ms) / 1000.0)
    }
}

/// Collects latency numbers per run on the main actor.
@MainActor
final class LatencyTracker {
    private(set) var snapshot = LatencySnapshot()
    private var runStart: Date?
    private var stepStart: Date?
    private var toolStart: Date?
    private var sawFirstToken = false
    private var lastStepFirstTokenRecorded = false

    func beginRun(providerName: String, model: String) {
        snapshot = LatencySnapshot(providerName: providerName, model: model)
        runStart = Date()
        stepStart = nil
        toolStart = nil
        sawFirstToken = false
        lastStepFirstTokenRecorded = false
    }

    func beginStep(step: Int, providerName: String, model: String) {
        let now = Date()
        stepStart = now
        toolStart = nil
        lastStepFirstTokenRecorded = false
        snapshot.steps = step
        snapshot.providerName = providerName
        snapshot.model = model
        if runStart == nil { runStart = now }
        refreshTotal(now: now)
    }

    func noteTextDelta() {
        let now = Date()
        if let stepStart, !lastStepFirstTokenRecorded {
            let ms = Int(now.timeIntervalSince(stepStart) * 1000)
            snapshot.lastFirstTokenMs = ms
            lastStepFirstTokenRecorded = true
            if !sawFirstToken {
                sawFirstToken = true
                if let runStart {
                    snapshot.firstTokenMs = Int(now.timeIntervalSince(runStart) * 1000)
                }
            }
        }
        refreshTotal(now: now)
    }

    func endStep() {
        let now = Date()
        if let stepStart, lastStepFirstTokenRecorded || true {
            snapshot.lastStepMs = Int(now.timeIntervalSince(stepStart) * 1000)
        }
        stepStart = nil
        refreshTotal(now: now)
    }

    func beginTool() {
        toolStart = Date()
    }

    func endTool() {
        let now = Date()
        if let start = toolStart {
            snapshot.lastToolMs = Int(now.timeIntervalSince(start) * 1000)
        }
        toolStart = nil
        refreshTotal(now: now)
    }

    func finish() {
        let now = Date()
        if let start = toolStart {
            snapshot.lastToolMs = Int(now.timeIntervalSince(start) * 1000)
            toolStart = nil
        }
        if let start = stepStart {
            snapshot.lastStepMs = Int(now.timeIntervalSince(start) * 1000)
            stepStart = nil
        }
        refreshTotal(now: now)
    }

    private func refreshTotal(now: Date) {
        if let runStart {
            snapshot.totalMs = Int(now.timeIntervalSince(runStart) * 1000)
        }
    }
}
