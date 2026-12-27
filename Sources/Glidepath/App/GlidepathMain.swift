import AppKit

/// Process entry point. `NSApplication.delegate` is weak, so the delegate is held in a static strong
/// reference for the lifetime of the process.
@main
enum GlidepathMain {
    @MainActor private static var appDelegate: AppDelegate?

    static func main() {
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
