@_exported import CoreGraphics

public final class SCRunningApplication {
    public var processID: pid_t = 0
}
public final class SCWindow {
    public var owningApplication: SCRunningApplication?
    public var windowID: CGWindowID = 0
    public let frame: CGRect = .zero
}
public final class SCDisplay {
    public var displayID: CGDirectDisplayID = 1
    public var width: Int = 1440
    public var height: Int = 900
}
public final class SCShareableContent {
    public var displays: [SCDisplay] = []
    public var windows: [SCWindow] = []
    public static func excludingDesktopWindows(_ excludeDesktopWindows: Bool, onScreenWindowsOnly: Bool) async throws -> SCShareableContent { SCShareableContent() }
}
public final class SCContentFilter {
    public init(display: SCDisplay, excludingWindows: [SCWindow]) {}
}
public enum SCCaptureResolutionType {
    case automatic, best, nominal
}
public final class SCStreamConfiguration {
    public var width: Int = 0
    public var height: Int = 0
    public var showsCursor: Bool = false
    public var captureResolution: SCCaptureResolutionType = .automatic
    public var scalesToFit: Bool = true
    public init() {}
}
public final class SCScreenshotManager {
    public static func captureImage(contentFilter: SCContentFilter, configuration: SCStreamConfiguration) async throws -> CGImage { CGImage() }
}
