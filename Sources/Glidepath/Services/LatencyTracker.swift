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
        if let firstTokenMs = firstTokenMs ?? lastFirstTokenMs { parts.append("first token \(Self.seconds(firstTokenMs))") }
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

/// Collects latency numbers per run on the main actor. Uses the monotonic system uptime clock instead of
/// wall-clock `Date`, so measured durations are immune to clock adjustments and cheaper to sample.
@MainActor
final class LatencyTracker {
    private(set) var snapshot = LatencySnapshot()
    private var runStart: UInt64?
    private var stepStart: UInt64?
    private var toolStart: UInt64?
    private var sawFirstToken = false
    private var lastStepFirstTokenRecorded = false

    private static func now() -> UInt64 {
        DispatchTime.now().uptimeNanoseconds
    }

    private static func milliseconds(from start: UInt64, to end: UInt64) -> Int {
        guard end >= start else { return 0 }
        return Int((end - start) / 1_000_000)
    }

    func beginRun(providerName: String, model: String) {
        snapshot = LatencySnapshot(providerName: providerName, model: model)
        runStart = Self.now()
        stepStart = nil
        toolStart = nil
        sawFirstToken = false
        lastStepFirstTokenRecorded = false
    }

    func beginStep(step: Int, providerName: String, model: String) {
        let now = Self.now()
        stepStart = now
        toolStart = nil
        lastStepFirstTokenRecorded = false
        snapshot.steps = step
        snapshot.providerName = providerName
        snapshot.model = model
        if runStart == nil { runStart = now }
        refreshTotal(now: now)
    }

    /// Records the first streamed token of a step once. Later deltas in the same step only refresh the total,
    /// so callers can invoke this for every delta before coalescing UI updates. Returns true when this delta
    /// was the step's first token (the caller should publish the HUD immediately).
    @discardableResult
    func noteTextDelta() -> Bool {
        let now = Self.now()
        var recordedFirstToken = false
        if let stepStart, !lastStepFirstTokenRecorded {
            snapshot.lastFirstTokenMs = Self.milliseconds(from: stepStart, to: now)
            lastStepFirstTokenRecorded = true
            recordedFirstToken = true
            if !sawFirstToken {
                sawFirstToken = true
                if let runStart {
                    snapshot.firstTokenMs = Self.milliseconds(from: runStart, to: now)
                }
            }
        }
        refreshTotal(now: now)
        return recordedFirstToken
    }

    func endStep() {
        let now = Self.now()
        if let stepStart {
            snapshot.lastStepMs = Self.milliseconds(from: stepStart, to: now)
        }
        stepStart = nil
        refreshTotal(now: now)
    }

    func beginTool() {
        toolStart = Self.now()
    }

    func endTool() {
        let now = Self.now()
        if let start = toolStart {
            snapshot.lastToolMs = Self.milliseconds(from: start, to: now)
        }
        toolStart = nil
        refreshTotal(now: now)
    }

    func finish() {
        let now = Self.now()
        if let start = toolStart {
            snapshot.lastToolMs = Self.milliseconds(from: start, to: now)
            toolStart = nil
        }
        if let start = stepStart {
            snapshot.lastStepMs = Self.milliseconds(from: start, to: now)
            stepStart = nil
        }
        refreshTotal(now: now)
    }

    private func refreshTotal(now: UInt64) {
        if let runStart {
            snapshot.totalMs = Self.milliseconds(from: runStart, to: now)
        }
    }
}
