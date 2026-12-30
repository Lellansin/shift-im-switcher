import AppKit
import Carbon
import CoreGraphics
import Foundation

// Marker tagged onto synthetic Return events so our listen-only tap ignores them.
private let kSyntheticMarker: Int64 = 0x53484946 // "SHIF"
private let kLeftShiftKeyCode: Int64 = 56
private let kRightShiftKeyCode: Int64 = 60
private let kReturnKeyCode: CGKeyCode = 36

private let kDisallowedModifiers: CGEventFlags = [
    .maskCommand,
    .maskControl,
    .maskAlternate,
    .maskSecondaryFn,
]

struct Config {
    var englishSourceID = "com.apple.keylayout.ABC"
    var chineseSourceID = "com.bytedance.inputmethod.doubaoime.pinyin"
    var candidateOwners = ["豆包输入法", "DoubaoIme"]
    var maxTapDuration: CFAbsoluteTime = 0.35
    var debounceSeconds: CFAbsoluteTime = 0.08
    var commitDelaySeconds: TimeInterval = 0.025
    var listSourcesOnly = false
    var showHelp = false

    static func parse(_ args: [String]) -> Config {
        var cfg = Config()
        var i = 1
        while i < args.count {
            let arg = args[i]
            switch arg {
            case "--english":
                if i + 1 < args.count { cfg.englishSourceID = args[i + 1]; i += 1 }
            case "--chinese":
                if i + 1 < args.count { cfg.chineseSourceID = args[i + 1]; i += 1 }
            case "--candidate-owner":
                if i + 1 < args.count {
                    cfg.candidateOwners = args[i + 1]
                        .split(separator: ",")
                        .map { $0.trimmingCharacters(in: .whitespaces) }
                        .filter { !$0.isEmpty }
                    i += 1
                }
            case "--max-tap-ms":
                if i + 1 < args.count, let ms = Double(args[i + 1]), ms > 0 {
                    cfg.maxTapDuration = ms / 1000.0
                    i += 1
                }
            case "--commit-delay-ms":
                if i + 1 < args.count, let ms = Double(args[i + 1]), ms >= 0 {
                    cfg.commitDelaySeconds = ms / 1000.0
                    i += 1
                }
            case "--list-sources":
                cfg.listSourcesOnly = true
            case "-h", "--help":
                cfg.showHelp = true
            default:
                break
            }
            i += 1
        }
        return cfg
    }
}

private func printUsage() {
    let text = """
    ShiftIMSwitcher — Non-blocking macOS Shift input-source switcher

    Usage:
      ShiftIMSwitcher [options]

    Options:
      --english <id>             English keyboard layout ID (default: com.apple.keylayout.ABC)
      --chinese <id>             CJK input method ID (default: com.bytedance.inputmethod.doubaoime.pinyin)
      --candidate-owner <names>  Comma-separated window owner names for active candidate detection
                                 (default: 豆包输入法,DoubaoIme)
      --max-tap-ms <ms>          Maximum solo Shift tap duration in ms (default: 350)
      --commit-delay-ms <ms>     Delay between committing composition and switching to ABC (default: 25)
      --list-sources             Print all enabled, selectable macOS input sources and exit
      -h, --help                 Show this help message
    """
    print(text)
}

private func listInputSources() {
    guard let list = TISCreateInputSourceList(nil, false)?.takeRetainedValue() as? [TISInputSource] else {
        return
    }
    for src in list {
        let selectable = (TISGetInputSourceProperty(src, kTISPropertyInputSourceIsSelectCapable)
            .map { Unmanaged<CFBoolean>.fromOpaque($0).takeUnretainedValue() == kCFBooleanTrue }) ?? false
        let enabled = (TISGetInputSourceProperty(src, kTISPropertyInputSourceIsEnabled)
            .map { Unmanaged<CFBoolean>.fromOpaque($0).takeUnretainedValue() == kCFBooleanTrue }) ?? false
        guard enabled && selectable else { continue }
        let id = TISGetInputSourceProperty(src, kTISPropertyInputSourceID)
            .map { Unmanaged<CFString>.fromOpaque($0).takeUnretainedValue() as String } ?? ""
        let name = TISGetInputSourceProperty(src, kTISPropertyLocalizedName)
            .map { Unmanaged<CFString>.fromOpaque($0).takeUnretainedValue() as String } ?? ""
        print("\(id)\t\(name)")
    }
}

private func logMsg(_ message: String) {
    let df = ISO8601DateFormatter()
    df.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let line = "[\(df.string(from: Date()))] \(message)\n"
    FileHandle.standardOutput.write(Data(line.utf8))
}

final class ShiftIMSwitcher {
    private let config: Config
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var permissionTimer: Timer?
    private var promptedOnce = false

    private var shiftActive = false
    private var shiftDownTime: CFAbsoluteTime = 0
    private var shiftCancelled = false
    private var lastToggleTime: CFAbsoluteTime = 0

    init(config: Config) {
        self.config = config
    }

    func start() {
        logMsg("ShiftIMSwitcher starting (english=\(config.englishSourceID), chinese=\(config.chineseSourceID))")
        if ensureAccessibilityAndInstallTap() {
            return
        }
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] timer in
            guard let self = self else { return }
            if self.ensureAccessibilityAndInstallTap() {
                timer.invalidate()
                self.permissionTimer = nil
            }
        }
    }

    @discardableResult
    private func ensureAccessibilityAndInstallTap() -> Bool {
        let trusted: Bool
        if !promptedOnce {
            promptedOnce = true
            let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            trusted = AXIsProcessTrustedWithOptions(opts)
        } else {
            trusted = AXIsProcessTrusted()
        }

        guard trusted else {
            logMsg("Waiting for Accessibility permission (System Settings -> Privacy & Security -> Accessibility -> ShiftIMSwitcher)...")
            return false
        }

        return installEventTap()
    }

    private func installEventTap() -> Bool {
        if eventTap != nil { return true }

        let mask: CGEventMask =
            (1 << CGEventType.flagsChanged.rawValue) |
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.leftMouseDown.rawValue) |
            (1 << CGEventType.rightMouseDown.rawValue) |
            (1 << CGEventType.otherMouseDown.rawValue) |
            (1 << CGEventType.scrollWheel.rawValue)

        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon = refcon else {
                return Unmanaged.passUnretained(event)
            }
            let switcher = Unmanaged<ShiftIMSwitcher>.fromOpaque(refcon).takeUnretainedValue()
            switcher.handleEvent(type: type, event: event)
            return Unmanaged.passUnretained(event)
        }

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .tailAppendEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: selfPtr
        ) else {
            logMsg("ERROR: CGEvent.tapCreate failed (check Accessibility permission)")
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        self.eventTap = tap
        self.runLoopSource = source
        logMsg("Installed non-blocking listenOnly CGEventTap successfully")
        return true
    }

    private func handleEvent(type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
                logMsg("Re-enabled listenOnly CGEventTap after \(type == .tapDisabledByTimeout ? "timeout" : "userInput")")
            }
            return
        }

        if event.getIntegerValueField(.eventSourceUserData) == kSyntheticMarker {
            return
        }

        switch type {
        case .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel:
            if shiftActive {
                shiftCancelled = true
            }
            return

        case .flagsChanged:
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
            let flags = event.flags
            let now = CFAbsoluteTimeGetCurrent()

            let isShiftKey = (keyCode == kLeftShiftKeyCode || keyCode == kRightShiftKeyCode)
            if !isShiftKey {
                if shiftActive {
                    shiftCancelled = true
                }
                return
            }

            let hasOtherMods = !flags.intersection(kDisallowedModifiers).isEmpty
            let shiftPressed = flags.contains(.maskShift)

            if shiftPressed {
                if hasOtherMods || shiftActive {
                    shiftCancelled = true
                } else {
                    shiftActive = true
                    shiftDownTime = now
                    shiftCancelled = false
                }
            } else if shiftActive {
                let elapsed = now - shiftDownTime
                let shouldToggle = !shiftCancelled
                    && !hasOtherMods
                    && elapsed > 0.005
                    && elapsed < config.maxTapDuration
                    && (now - lastToggleTime) > config.debounceSeconds

                shiftActive = false
                shiftCancelled = false

                if shouldToggle {
                    lastToggleTime = now
                    DispatchQueue.main.async { [weak self] in
                        self?.toggleInputSource()
                    }
                }
            }

        default:
            break
        }
    }

    private func currentInputSourceID() -> String? {
        guard let cur = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let ptr = TISGetInputSourceProperty(cur, kTISPropertyInputSourceID) else {
            return nil
        }
        return Unmanaged<CFString>.fromOpaque(ptr).takeUnretainedValue() as String
    }

    @discardableResult
    private func selectInputSource(id: String) -> Bool {
        let filter = [kTISPropertyInputSourceID as String: id] as CFDictionary
        guard let list = TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource],
              let source = list.first else {
            logMsg("ERROR: Input source not found: \(id)")
            return false
        }
        let status = TISSelectInputSource(source)
        if status != noErr {
            logMsg("ERROR: TISSelectInputSource(\(id)) failed with status=\(status)")
            return false
        }
        return true
    }

    private func isCandidateBarVisible() -> Bool {
        guard !config.candidateOwners.isEmpty,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return false
        }
        for win in windows {
            let owner = win[kCGWindowOwnerName as String] as? String ?? ""
            let matched = config.candidateOwners.contains { token in
                owner.localizedCaseInsensitiveContains(token)
            }
            guard matched else { continue }

            let layer = win[kCGWindowLayer as String] as? Int ?? 0
            let alpha = win[kCGWindowAlpha as String] as? Double ?? 0
            guard layer >= 1000, alpha > 0.01 else { continue }

            if let bounds = win[kCGWindowBounds as String] as? [String: Any],
               let w = bounds["Width"] as? Double,
               let h = bounds["Height"] as? Double,
               w >= 40, h >= 16 {
                return true
            }
        }
        return false
    }

    private func postSyntheticReturn() {
        guard let src = CGEventSource(stateID: .hidSystemState),
              let down = CGEvent(keyboardEventSource: src, virtualKey: kReturnKeyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: src, virtualKey: kReturnKeyCode, keyDown: false) else {
            return
        }
        down.flags = []
        up.flags = []
        down.setIntegerValueField(.eventSourceUserData, value: kSyntheticMarker)
        up.setIntegerValueField(.eventSourceUserData, value: kSyntheticMarker)
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }

    private func toggleInputSource() {
        guard let current = currentInputSourceID() else { return }

        if current == config.englishSourceID {
            if selectInputSource(id: config.chineseSourceID) {
                logMsg("Switch: \(config.englishSourceID) -> \(config.chineseSourceID)")
            }
        } else {
            if current == config.chineseSourceID && isCandidateBarVisible() {
                logMsg("Candidate bar visible -> posting Return to commit raw text, then switching to \(config.englishSourceID)")
                postSyntheticReturn()
                DispatchQueue.main.asyncAfter(deadline: .now() + config.commitDelaySeconds) { [weak self] in
                    guard let self = self else { return }
                    if self.selectInputSource(id: self.config.englishSourceID) {
                        logMsg("Switch: \(self.config.chineseSourceID) (committed) -> \(self.config.englishSourceID)")
                    }
                }
            } else if selectInputSource(id: config.englishSourceID) {
                logMsg("Switch: \(current) -> \(config.englishSourceID)")
            }
        }
    }
}

let config = Config.parse(CommandLine.arguments)
if config.showHelp {
    printUsage()
    exit(0)
}
if config.listSourcesOnly {
    listInputSources()
    exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let switcher = ShiftIMSwitcher(config: config)
switcher.start()
app.run()
