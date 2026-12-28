import Foundation

/// Private per-user store for API keys.
///
/// Keys live in `~/Library/Application Support/Glidepath/secrets.json` with POSIX permissions 0600 inside a
/// 0700 directory — never in settings.json, logs, or the macOS login Keychain. A locally signed build has no
/// Team ID, so macOS binds Keychain items to each binary's cdhash and pops an approval dialog after every
/// rebuild (blocking launch and the first model request for seconds). A private file keeps keys across
/// rebuilds with no dialogs and reads in microseconds.
enum SecretStore {
    private static let lock = NSLock()
    private static var fileURL: URL = defaultFileURL()
    private static var cache: [String: String]?
    private static var loaded = false

    static func defaultFileURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Glidepath").appendingPathComponent("secrets.json")
    }

    /// Points the store at another file (used by tests and tools).
    static func configure(fileURL: URL) {
        lock.lock()
        self.fileURL = fileURL
        cache = nil
        loaded = false
        lock.unlock()
    }

    static func read(account: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        ensureLoadedLocked()
        return cache?[account] ?? ""
    }

    static func write(_ value: String, account: String) throws {
        lock.lock()
        defer { lock.unlock() }
        ensureLoadedLocked()
        var dict = cache ?? [:]
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            dict.removeValue(forKey: account)
        } else {
            dict[account] = trimmed
        }
        try persistLocked(dict)
        cache = dict
    }

    static func delete(account: String) {
        lock.lock()
        defer { lock.unlock() }
        ensureLoadedLocked()
        var dict = cache ?? [:]
        guard dict.removeValue(forKey: account) != nil else { return }
        try? persistLocked(dict)
        cache = dict
    }

    private static func ensureLoadedLocked() {
        guard !loaded else { return }
        loaded = true
        guard let data = try? Data(contentsOf: fileURL),
              let dict = try? JSONDecoder().decode([String: String].self, from: data) else {
            cache = [:]
            return
        }
        cache = dict
    }

    private static func persistLocked(_ dict: [String: String]) throws {
        let fm = FileManager.default
        let directory = fileURL.deletingLastPathComponent()
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(dict)
        try data.write(to: fileURL, options: [.atomic])
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}
