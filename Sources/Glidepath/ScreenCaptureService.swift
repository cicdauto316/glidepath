import AppKit
import CoreGraphics
import Foundation
import GlidepathCore
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

/// Maps coordinates in a captured screenshot (top-left origin, pixels) into global Quartz display
/// coordinates (top-left origin of the main display, points) used by CGEvent.
struct ScreenGeometry: Equatable, Sendable {
    let displayID: CGDirectDisplayID
    let pixelWidth: Int
    let pixelHeight: Int
    /// Bounds of the display in global Quartz points.
    let cgBounds: CGRect

    var scaleX: CGFloat { cgBounds.width / CGFloat(max(1, pixelWidth)) }
    var scaleY: CGFloat { cgBounds.height / CGFloat(max(1, pixelHeight)) }

    func cgPoint(pixelX: CGFloat, pixelY: CGFloat) -> CGPoint {
        CGPoint(x: cgBounds.minX + pixelX * scaleX, y: cgBounds.minY + pixelY * scaleY)
    }

    func cgPoint(pixel: CGPoint) -> CGPoint {
        cgPoint(pixelX: pixel.x, pixelY: pixel.y)
    }
}

struct ScreenCaptureResult: Sendable {
    let image: ImageAttachment
    let geometry: ScreenGeometry
    /// Signature of the raw frame (menu-bar rows excluded) used for settle detection.
    let signature: UInt64?
}

/// One unencoded screenshot frame. JPEG encoding is deferred until settle detection picks the final frame, so
/// intermediate check frames are cheap.
struct CapturedFrame: @unchecked Sendable {
    let image: CGImage
    let geometry: ScreenGeometry
    let signature: UInt64?
}

enum ScreenCaptureError: LocalizedError {
    case permissionDenied
    case noDisplay
    case encodingFailed(String)

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Screen Recording permission is not granted. Open Glidepath → Settings → Permissions, enable Screen Recording, then reopen Glidepath."
        case .noDisplay:
            return "No active display was available to capture."
        case .encodingFailed(let detail):
            return "Could not encode the screenshot: \(detail)"
        }
    }
}

/// Captures fresh, cursor-free frames of the display under the pointer (falling back to the main display).
/// Glidepath's own windows (floating bar, overlays, confirmation dialog) are excluded from the capture so the
/// model sees the user's real screen and annotations never pollute coordinates.
@MainActor
final class ScreenCaptureService {
    static func displayID(for screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    static func activeDisplayID() -> CGDirectDisplayID {
        let mouse = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }),
           let id = displayID(for: screen) {
            return id
        }
        return CGMainDisplayID()
    }

    private struct ShareableContentCache {
        let content: SCShareableContent
        let fetchedAt: CFAbsoluteTime
    }

    /// The windows/displays list is only reused across the frames of one settle-check burst (tens of
    /// milliseconds apart); it expires well before the next model step so window changes are always seen.
    private static let shareableContentTTL: CFAbsoluteTime = 0.3
    private var shareableCache: ShareableContentCache?

    private struct FilterCache {
        let displayID: CGDirectDisplayID
        let filter: SCContentFilter
        let configuration: SCStreamConfiguration
        let createdAt: CFAbsoluteTime
    }
    private var filterCache: FilterCache?

    /// Warms ScreenCaptureKit's daemon connection and shareable-content cache at launch so the first task's
    /// screenshot takes the same ~25 ms as later ones instead of a cold ~280 ms.
    func prewarm() async {
        guard CGPreflightScreenCaptureAccess() else { return }
        _ = try? await shareableContent()
        _ = try? await captureFrame()
    }

    private func shareableContent() async throws -> SCShareableContent {
        let now = CFAbsoluteTimeGetCurrent()
        if let cache = shareableCache, now - cache.fetchedAt < Self.shareableContentTTL {
            return cache.content
        }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            shareableCache = ShareableContentCache(content: content, fetchedAt: CFAbsoluteTimeGetCurrent())
            return content
        } catch {
            throw ScreenCaptureError.encodingFailed(error.localizedDescription)
        }
    }

    /// Grabs the latest raw frame of the active display. `computeSignature` is only needed by settle detection.
    func captureFrame(computeSignature: Bool = false) async throws -> CapturedFrame {
        guard CGPreflightScreenCaptureAccess() else {
            throw ScreenCaptureError.permissionDenied
        }

        let content = try await shareableContent()
        guard !content.displays.isEmpty else { throw ScreenCaptureError.noDisplay }

        let preferredID = Self.activeDisplayID()
        guard let display = content.displays.first(where: { $0.displayID == preferredID }) ?? content.displays.first else {
            throw ScreenCaptureError.noDisplay
        }

        // Reuse the filter and stream configuration across the frames of one settle burst (same display, same
        // own-window exclusions); rebuilding them for every frame costs several milliseconds per capture.
        let now = CFAbsoluteTimeGetCurrent()
        let filter: SCContentFilter
        let configuration: SCStreamConfiguration
        if let cached = filterCache, cached.displayID == display.displayID, now - cached.createdAt < Self.shareableContentTTL {
            filter = cached.filter
            configuration = cached.configuration
        } else {
            let ownPID = getpid()
            let ownWindows = content.windows.filter { $0.owningApplication?.processID == ownPID }
            filter = SCContentFilter(display: display, excludingWindows: ownWindows)
            configuration = SCStreamConfiguration()
            configuration.width = display.width
            configuration.height = display.height
            configuration.showsCursor = false
            configuration.captureResolution = .best
            configuration.scalesToFit = true
            filterCache = FilterCache(displayID: display.displayID, filter: filter, configuration: configuration, createdAt: now)
        }

        let cgImage: CGImage
        do {
            cgImage = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        } catch {
            throw ScreenCaptureError.encodingFailed(error.localizedDescription)
        }

        let bounds = CGDisplayBounds(display.displayID)
        let geometry = ScreenGeometry(
            displayID: display.displayID,
            pixelWidth: cgImage.width,
            pixelHeight: cgImage.height,
            cgBounds: bounds
        )
        let signature: UInt64?
        if computeSignature {
            signature = await Task.detached(priority: .userInitiated) { Self.frameSignature(cgImage) }.value
        } else {
            signature = nil
        }
        return CapturedFrame(image: cgImage, geometry: geometry, signature: signature)
    }

    /// Encodes a raw frame as JPEG and packages it for the model conversation. When `maxEdge` is positive the
    /// frame is downscaled so its longest edge is at most that many pixels; `geometry` still maps the smaller
    /// image's pixel grid onto the display.
    func encodeFrame(_ frame: CapturedFrame, jpegQuality: Double = 0.82, maxEdge: Int = 0) async throws -> ScreenCaptureResult {
        let quality = min(1.0, max(0.3, jpegQuality))
        let cgImage = frame.image
        let attachment = try await Task.detached(priority: .userInitiated) { () throws -> ImageAttachment in
            let output = maxEdge > 0 ? Self.downscaled(cgImage, maxEdge: maxEdge) : cgImage
            let data = try Self.encodeJPEG(output, quality: quality)
            return ImageAttachment(
                mimeType: "image/jpeg",
                data: data,
                width: output.width,
                height: output.height,
                source: .screen,
                label: "Screen"
            )
        }.value
        // The geometry must describe the exact pixel grid of the image the model receives (which may be
        // downscaled), so every x/y the model reports maps back onto the display without drift.
        let geometry = ScreenGeometry(
            displayID: frame.geometry.displayID,
            pixelWidth: attachment.width ?? cgImage.width,
            pixelHeight: attachment.height ?? cgImage.height,
            cgBounds: frame.geometry.cgBounds
        )
        return ScreenCaptureResult(image: attachment, geometry: geometry, signature: frame.signature)
    }

    /// Aspect-preserving downscale. Returns the original image when it already fits.
    nonisolated static func downscaled(_ image: CGImage, maxEdge: Int) -> CGImage {
        let width = image.width
        let height = image.height
        let longest = max(width, height)
        guard maxEdge > 0, longest > maxEdge, width > 0, height > 0 else { return image }
        let ratio = Double(maxEdge) / Double(longest)
        let targetWidth = max(1, Int((Double(width) * ratio).rounded()))
        let targetHeight = max(1, Int((Double(height) * ratio).rounded()))
        guard let context = CGContext(
            data: nil,
            width: targetWidth,
            height: targetHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return image }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
        return context.makeImage() ?? image
    }

    /// One-shot capture (frame + JPEG).
    func captureActiveDisplay(jpegQuality: Double = 0.82) async throws -> ScreenCaptureResult {
        let frame = try await captureFrame()
        return try await encodeFrame(frame, jpegQuality: jpegQuality)
    }

    /// Order-sensitive FNV-1a over every 8th byte of the frame, skipping the top ~3.5% of rows (the menu bar,
    /// where the clock ticks every second) so a ticking clock alone never looks like screen motion. A still
    /// screen yields the same signature; menus, dialogs, popovers, typing or animations below the menu bar
    /// change it. Returns nil when the frame has no readable backing data.
    nonisolated static func frameSignature(_ image: CGImage) -> UInt64? {
        guard let cfData = image.dataProvider?.data else { return nil }
        // Read the provider's backing bytes directly instead of bridging the whole frame into `Data`.
        let length = CFDataGetLength(cfData)
        guard length > 0, let base = CFDataGetBytePtr(cfData) else { return nil }
        let height = max(1, image.height)
        let rowBytes = max(1, image.bytesPerRow)
        let topRows = min(height / 2, max(1, Int(Double(height) * 0.035)))
        let start = min(length, topRows * rowBytes)
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        var offset = start
        while offset < length {
            hash ^= UInt64(base[offset])
            hash = hash &* 0x0000_0100_0000_01b3
            offset += 8
        }
        return hash
    }

    private nonisolated static func encodeJPEG(_ image: CGImage, quality: Double) throws -> Data {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output as CFMutableData,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            throw ScreenCaptureError.encodingFailed("Could not create an image destination.")
        }
        let options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw ScreenCaptureError.encodingFailed("The JPEG encoder rejected the frame.")
        }
        return output as Data
    }
}
