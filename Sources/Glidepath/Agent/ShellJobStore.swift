import Foundation

/// Runs shell commands detached from the agent loop and remembers their output in a temporary log file.
/// Used by `run_command(background=true)` and `check_command`.
final class ShellJobStore: @unchecked Sendable {
    static let shared = ShellJobStore()

    struct Job: Sendable {
        let id: String
        let command: String
        let pid: Int32
        let logURL: URL
        let startedAt: Date
        var exitCode: Int32?
        var finishedAt: Date?
        var isRunning: Bool { exitCode == nil }
    }

    private let lock = NSLock()
    private var jobs: [String: Job] = [:]
    private var processes: [String: Process] = [:]
    private var order: [String] = []
    private var counter = 0
    private let directory: URL

    init() {
        let base = FileManager.default.temporaryDirectory
        directory = base.appendingPathComponent("GlidepathJobs", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func start(command: String) throws -> Job {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lc", command]
        var env = ProcessInfo.processInfo.environment
        let defaultPath = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        if let path = env["PATH"], !path.isEmpty {
            env["PATH"] = "\(defaultPath):\(path)"
        } else {
            env["PATH"] = defaultPath
        }
        env["TERM"] = "dumb"
        env["NO_COLOR"] = "1"
        process.environment = env

        let id: String = lock.withLock {
            counter += 1
            return String(format: "job-%d", counter)
        }
        let logURL = directory.appendingPathComponent("\(id).log")
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        let handle = try FileHandle(forWritingTo: logURL)
        process.standardOutput = handle
        process.standardError = handle
        process.standardInput = FileHandle.nullDevice

        let startedAt = Date()
        process.terminationHandler = { [weak self] proc in
            try? handle.close()
            self?.lock.withLock {
                if var job = self?.jobs[id] {
                    job.exitCode = proc.terminationStatus
                    job.finishedAt = Date()
                    self?.jobs[id] = job
                }
                self?.processes.removeValue(forKey: id)
            }
        }
        try process.run()
        let job = Job(
            id: id,
            command: command,
            pid: process.processIdentifier,
            logURL: logURL,
            startedAt: startedAt,
            exitCode: nil,
            finishedAt: nil
        )
        lock.withLock {
            jobs[id] = job
            processes[id] = process
            order.append(id)
        }
        return job
    }

    func terminate(id: String) -> Bool {
        let process: Process? = lock.withLock { processes[id] }
        guard let process, process.isRunning else { return false }
        process.terminate()
        return true
    }

    /// Text summary of one job (with its latest output) or of every job when `id` is nil.
    func describe(id: String?, stop: Bool) -> String {
        if let id {
            guard let job: Job = lock.withLock({ jobs[id] }) else {
                return "No background command with id \"\(id)\"."
            }
            var stopped = false
            if stop {
                stopped = terminate(id: id)
            }
            let current: Job = lock.withLock { jobs[id] ?? job }
            var header = "\(current.id) (pid \(current.pid)): \(current.command)"
            if let code = current.exitCode {
                header += "\nexited with code \(code)"
            } else {
                header += stopped ? "\nterminated" : "\nstill running"
            }
            let output = readOutput(for: current, limit: 12_000)
            return output.isEmpty ? header + "\n(no output yet)" : header + "\n" + output
        }
        let all: [Job] = lock.withLock { order.compactMap { jobs[$0] } }
        guard !all.isEmpty else { return "No background commands have been started." }
        let lines = all.map { job -> String in
            let state = job.exitCode.map { "exited \($0)" } ?? "running"
            return "- \(job.id) [\(state)] pid \(job.pid): \(job.command.prefix(120))"
        }
        return lines.joined(separator: "\n")
    }

    private func readOutput(for job: Job, limit: Int) -> String {
        guard let data = try? Data(contentsOf: job.logURL), !data.isEmpty else { return "" }
        let slice = data.count > limit ? data.suffix(limit) : data
        var text = String(decoding: slice, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if data.count > limit {
            text = "… (last \(limit) bytes)\n" + text
        }
        return text
    }
}
