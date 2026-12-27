import AppKit
import ApplicationServices
import Carbon
import CoreGraphics
import Foundation
import GlidepathCore

private let glidepathHotKeySignature: OSType = 0x474C4450 // 'GLDP'
private let glidepathMainHotKeyID: UInt32 = 1
private let glidepathToggleModeHotKeyID: UInt32 = 2

private func glidepathCarbonHotKeyHandler(
    _ nextHandler: EventHandlerCallRef?,
    _ event: EventRef?,
    _ userInfo: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let event, let userInfo else { return OSStatus(eventNotHandledErr) }
    var hotKeyID = EventHotKeyID()
    let status = GetEventParameter(
        event,
        EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID),
        nil,
        MemoryLayout<EventHotKeyID>.size,
        nil,
        &hotKeyID
    )
    guard status == noErr, hotKeyID.signature == glidepathHotKeySignature else {
        return OSStatus(eventNotHandledErr)
    }
    let manager = Unmanaged<HotkeyManager>.fromOpaque(userInfo).takeUnretainedValue()
    let id = hotKeyID.id
    Task { @MainActor in
        manager.handleCarbonHotKey(id: id)
    }
    return noErr
}

private func glidepathEscapeTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let manager = Unmanaged<HotkeyManager>.fromOpaque(userInfo).takeUnretainedValue()
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        Task { @MainActor in manager.reenableEscapeTap() }
        return Unmanaged.passUnretained(event)
    }
    guard type == .keyDown else { return Unmanaged.passUnretained(event) }
    if event.getIntegerValueField(.eventSourceUserData) == InputController.syntheticUserDataMagic {
        return Unmanaged.passUnretained(event)
    }
    if event.getIntegerValueField(.keyboardEventAutorepeat) != 0 {
        return Unmanaged.passUnretained(event)
    }
    guard event.getIntegerValueField(.keyboardEventKeycode) == 53 else {
        return Unmanaged.passUnretained(event)
    }
    Task { @MainActor in manager.handleEscapeKey() }
    return Unmanaged.passUnretained(event)
}

/// Global hotkeys and stop gestures:
/// - The configurable main hotkey (default ⌃Space) uses Carbon hot keys, so it works before Accessibility is granted.
/// - Double-Esc is detected through a listen-only event tap when Accessibility is granted, with a local monitor
///   fallback while one of Glidepath's own windows is key.
/// - ⌘D toggles voice/typing. It is registered globally only while Glidepath is listening in voice mode (so it never
///   steals ⌘D from other apps during normal work) and is handled locally whenever the bar is key.
@MainActor
final class HotkeyManager {
    var onMainHotkey: (() -> Void)?
    var onToggleMode: (() -> Void)?
    var onDoubleEscape: (() -> Void)?

    private var mainHotKeyRef: EventHotKeyRef?
    private var toggleHotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private var escapeTap: CFMachPort?
    private var escapeSource: CFRunLoopSource?
    private var localKeyMonitor: Any?
    private var installed = false
    private var lastEscapeAt: Date?

    func install() {
        guard !installed else { return }
        installed = true
        installCarbonHandler()
        installEscapeTap()
        installLocalMonitor()
    }

    func uninstall() {
        guard installed else { return }
        installed = false
        unregisterMainHotkey()
        setToggleModeHotkeyEnabled(false)
        if let handlerRef {
            RemoveEventHandler(handlerRef)
            self.handlerRef = nil
        }
        if let escapeSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), escapeSource, CFRunLoopMode.commonModes)
            self.escapeSource = nil
        }
        if let escapeTap {
            CGEvent.tapEnable(tap: escapeTap, enable: false)
            CFMachPortInvalidate(escapeTap)
            self.escapeTap = nil
        }
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
    }

    // MARK: - Main hotkey (Carbon)

    @discardableResult
    func updateMainHotkey(_ hotkey: HotkeyConfig) -> Bool {
        unregisterMainHotkey()
        guard installed else { return false }
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: glidepathHotKeySignature, id: glidepathMainHotKeyID)
        let status = RegisterEventHotKey(
            hotkey.keyCode,
            Self.carbonModifiers(hotkey.modifiers),
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if status == noErr {
            mainHotKeyRef = ref
            return true
        }
        return false
    }

    func setToggleModeHotkeyEnabled(_ enabled: Bool) {
        if enabled {
            guard toggleHotKeyRef == nil, installed else { return }
            var ref: EventHotKeyRef?
            let hotKeyID = EventHotKeyID(signature: glidepathHotKeySignature, id: glidepathToggleModeHotKeyID)
            let status = RegisterEventHotKey(
                UInt32(kVK_ANSI_D),
                UInt32(cmdKey),
                hotKeyID,
                GetApplicationEventTarget(),
                0,
                &ref
            )
            if status == noErr {
                toggleHotKeyRef = ref
            }
        } else if let ref = toggleHotKeyRef {
            UnregisterEventHotKey(ref)
            toggleHotKeyRef = nil
        }
    }

    private func unregisterMainHotkey() {
        if let ref = mainHotKeyRef {
            UnregisterEventHotKey(ref)
            mainHotKeyRef = nil
        }
    }

    private func installCarbonHandler() {
        guard handlerRef == nil else { return }
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            glidepathCarbonHotKeyHandler,
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &handlerRef
        )
        if status != noErr {
            handlerRef = nil
        }
    }

    func handleCarbonHotKey(id: UInt32) {
        switch id {
        case glidepathMainHotKeyID:
            onMainHotkey?()
        case glidepathToggleModeHotKeyID:
            onToggleMode?()
        default:
            break
        }
    }

    private static func carbonModifiers(_ modifiers: [String]) -> UInt32 {
        var flags: UInt32 = 0
        for modifier in modifiers {
            switch modifier.lowercased() {
            case "control", "ctrl": flags |= UInt32(controlKey)
            case "option", "alt": flags |= UInt32(optionKey)
            case "shift": flags |= UInt32(shiftKey)
            case "command", "cmd": flags |= UInt32(cmdKey)
            default: break
            }
        }
        return flags
    }

    // MARK: - Double Esc

    private func installEscapeTap() {
        guard escapeTap == nil, AXIsProcessTrusted() else { return }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: glidepathEscapeTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            return
        }
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            CFMachPortInvalidate(tap)
            return
        }
        escapeTap = tap
        escapeSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, CFRunLoopMode.commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    /// Call after Accessibility permission is granted so the global Esc-Esc tap can be installed.
    func refreshEscapeTap() {
        if escapeTap == nil {
            installEscapeTap()
        } else if let escapeTap {
            CGEvent.tapEnable(tap: escapeTap, enable: true)
        }
    }

    func reenableEscapeTap() {
        if let escapeTap {
            CGEvent.tapEnable(tap: escapeTap, enable: true)
        }
    }

    private func installLocalMonitor() {
        guard localKeyMonitor == nil else { return }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let consumed = MainActor.assumeIsolated { () -> Bool in
                self?.handleLocalKeyDown(event) ?? false
            }
            return consumed ? nil : event
        }
    }

    private func handleLocalKeyDown(_ event: NSEvent) -> Bool {
        if event.keyCode == UInt16(kVK_Escape) {
            let blocked: NSEvent.ModifierFlags = [.command, .option, .control]
            if event.modifierFlags.intersection(blocked).isEmpty {
                if !event.isARepeat { handleEscapeKey() }
                return false
            }
        }
        if event.keyCode == UInt16(kVK_ANSI_D), !event.isARepeat {
            let relevant = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if relevant == [.command] {
                onToggleMode?()
                return true
            }
        }
        return false
    }

    func handleEscapeKey() {
        let now = Date()
        if let last = lastEscapeAt, now.timeIntervalSince(last) <= 0.65 {
            lastEscapeAt = nil
            onDoubleEscape?()
        } else {
            lastEscapeAt = now
        }
    }
}
