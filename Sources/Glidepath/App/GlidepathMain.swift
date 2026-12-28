import AppKit
import Darwin
import GlidepathCore

/// Process entry point. `NSApplication.delegate` is weak, so the delegate is held in a static strong
/// reference for the lifetime of the process.
@main
enum GlidepathMain {
    @MainActor private static var appDelegate: AppDelegate?
    /// Held open for the lifetime of the process so the single-instance `flock` stays held.
    private static var instanceLockFD: Int32 = -1

    static let showBarNotification = Notification.Name("com.glidepath.app.showBar")
    /// Scripting/Shortcuts hook: post this distributed notification to toggle the centered pill exactly like
    /// the main hotkey does.
    static let toggleBarNotification = Notification.Name("com.glidepath.app.toggleBar")

    /// Runs isolated by `GLIDEPATH_DATA_DIR` (demos, tests, QA) listen and post on `.isolated` names so they can
    /// never toggle — or be toggled by — the user's real Glidepath instance.
    static var activeShowBarNotification: Notification.Name {
        isolated ? Notification.Name("com.glidepath.app.showBar.isolated") : showBarNotification
    }
    static var activeToggleBarNotification: Notification.Name {
        isolated ? Notification.Name("com.glidepath.app.toggleBar.isolated") : toggleBarNotification
    }
    private static var isolated: Bool {
        ProcessInfo.processInfo.environment["GLIDEPATH_DATA_DIR"] != nil
    }

    /// Ensures only one Glidepath runs per user. An exclusive `flock` on a lock file in Application Support is
    /// released automatically when the process exits, and unlike LaunchServices' running-app table it also
    /// catches instances launched by executing the binary directly — otherwise opening the app while such an
    /// instance runs starts a second copy with a second floating bar and duplicate hotkeys.
    private static func acquireSingleInstanceLock() -> Bool {
        let directory = GlidepathPaths.dataDirectory()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let lockURL = directory.appendingPathComponent("instance.lock")
        let fd = open(lockURL.path, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0 else { return true } // Never refuse to start because of a lock-file problem.
        if flock(fd, LOCK_EX | LOCK_NB) != 0 {
            close(fd)
            return false
        }
        instanceLockFD = fd
        return true
    }

    static func main() {
        guard acquireSingleInstanceLock() else {
            // Another instance already owns the bar and hotkeys: ask it to show itself, then exit quietly.
            DistributedNotificationCenter.default().postNotificationName(
                activeShowBarNotification,
                object: nil,
                userInfo: nil,
                deliverImmediately: true
            )
            exit(0)
        }
        MainActor.assumeIsolated {
            let app = NSApplication.shared
            _ = app.setActivationPolicy(.accessory)
            let delegate = AppDelegate()
            appDelegate = delegate
            app.delegate = delegate
            app.run()
        }
    }
}
