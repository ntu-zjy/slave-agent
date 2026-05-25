import AppKit
import CoreGraphics
import Foundation

final class KeyboardMonitorService {
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var flushTimer: Timer?
    private var buffer = ""
    private var latestContext: KeyboardContext?

    private var settingsProvider: (() -> AppSettings)?
    private var eventHandler: ((WorkEvent) -> Void)?
    private var errorHandler: ((String) -> Void)?

    var isRunning: Bool {
        eventTap != nil
    }

    @discardableResult
    func start(
        settingsProvider: @escaping () -> AppSettings,
        eventHandler: @escaping (WorkEvent) -> Void,
        errorHandler: @escaping (String) -> Void
    ) -> Bool {
        stop()

        let settings = settingsProvider()
        guard settings.enableKeyboardCapture else {
            errorHandler("键盘检测未开启，请先在设置里打开。")
            return false
        }

        self.settingsProvider = settingsProvider
        self.eventHandler = eventHandler
        self.errorHandler = errorHandler

        guard requestKeyboardAccessIfNeeded() else {
            errorHandler("键盘检测需要开启输入监控权限。")
            return false
        }

        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: KeyboardMonitorService.eventCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            errorHandler("键盘检测启动失败，请确认输入监控权限已开启。")
            return false
        }

        eventTap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        scheduleFlushTimer(interval: settings.keyboardFlushSeconds)
        return true
    }

    func stop() {
        flush()
        flushTimer?.invalidate()
        flushTimer = nil

        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }

        if let eventTap {
            CGEvent.tapEnable(tap: eventTap, enable: false)
        }

        runLoopSource = nil
        eventTap = nil
        settingsProvider = nil
        eventHandler = nil
        errorHandler = nil
        latestContext = nil
        buffer = ""
    }

    func pause() {
        flush()
        if let eventTap {
            CGEvent.tapEnable(tap: eventTap, enable: false)
        }
        flushTimer?.invalidate()
        flushTimer = nil
    }

    func resume() {
        guard let settingsProvider, let eventHandler, let errorHandler else {
            return
        }
        start(settingsProvider: settingsProvider, eventHandler: eventHandler, errorHandler: errorHandler)
    }

    private func handle(event: CGEvent, type: CGEventType) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let eventTap {
                CGEvent.tapEnable(tap: eventTap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        guard type == .keyDown,
              let settings = settingsProvider?(),
              settings.enableKeyboardCapture else {
            return Unmanaged.passUnretained(event)
        }

        let flags = event.flags
        if flags.contains(.maskCommand) || flags.contains(.maskControl) {
            return Unmanaged.passUnretained(event)
        }

        guard let context = currentContext(settings: settings) else {
            return Unmanaged.passUnretained(event)
        }

        if let latestContext, latestContext.signature != context.signature {
            flush()
        }
        latestContext = context

        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        if keyCode == 51 {
            if !buffer.isEmpty {
                buffer.removeLast()
            }
            return Unmanaged.passUnretained(event)
        }

        let text = event.keyboardText()
        guard !text.isEmpty else {
            return Unmanaged.passUnretained(event)
        }

        buffer += text
        if buffer.count >= 180 || text.contains("\n") {
            flush()
        }

        return Unmanaged.passUnretained(event)
    }

    private func currentContext(settings: AppSettings) -> KeyboardContext? {
        guard let app = NSWorkspace.shared.frontmostApplication else {
            return nil
        }

        let appName = app.localizedName ?? "未知应用"
        let bundleID = app.bundleIdentifier ?? ""
        guard !PrivacyFilter.isBlacklisted(
            bundleID: bundleID,
            appName: appName,
            blacklist: settings.appBlacklist
        ) else {
            return nil
        }

        let title = frontmostWindowTitle(for: app.processIdentifier)
        return KeyboardContext(
            appName: appName,
            bundleID: bundleID,
            windowTitle: title ?? "",
            signature: [bundleID, appName, title ?? ""].joined(separator: "|")
        )
    }

    private func flush() {
        guard let settings = settingsProvider?(),
              let context = latestContext else {
            buffer = ""
            return
        }

        let trimmed = buffer
            .replacingOccurrences(of: "\n\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        buffer = ""

        guard trimmed.count >= 3 else {
            return
        }

        let filtered = PrivacyFilter.redact(trimmed, sensitiveWords: settings.sensitiveWords)
        let event = WorkEvent(
            type: .keyboardInput,
            source: "键盘 · \(context.appName)",
            text: filtered.text,
            metadata: [
                "app_name": context.appName,
                "bundle_id": context.bundleID,
                "window_title": context.windowTitle
            ],
            sensitivity: filtered.touched ? .redacted : .normal
        )
        eventHandler?(event)
    }

    private func scheduleFlushTimer(interval: TimeInterval) {
        flushTimer?.invalidate()
        flushTimer = Timer.scheduledTimer(withTimeInterval: max(10, interval), repeats: true) { [weak self] _ in
            self?.flush()
        }
    }

    private func requestKeyboardAccessIfNeeded() -> Bool {
        PrivacyPermissionService.requestInputMonitoringAccess().isAuthorized
    }

    private func frontmostWindowTitle(for pid: pid_t) -> String? {
        guard let windowList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return nil
        }

        for window in windowList {
            let ownerPID = window[kCGWindowOwnerPID as String] as? pid_t
            let layer = window[kCGWindowLayer as String] as? Int
            guard ownerPID == pid, layer == 0 else {
                continue
            }
            if let name = window[kCGWindowName as String] as? String,
               !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return name
            }
        }

        return nil
    }

    private static let eventCallback: CGEventTapCallBack = { _, type, event, userInfo in
        guard let userInfo else {
            return Unmanaged.passUnretained(event)
        }
        let monitor = Unmanaged<KeyboardMonitorService>.fromOpaque(userInfo).takeUnretainedValue()
        return monitor.handle(event: event, type: type)
    }
}

private struct KeyboardContext {
    var appName: String
    var bundleID: String
    var windowTitle: String
    var signature: String
}

private extension CGEvent {
    func keyboardText() -> String {
        let keyCode = getIntegerValueField(.keyboardEventKeycode)
        if keyCode == 36 || keyCode == 76 {
            return "\n"
        }
        if keyCode == 48 {
            return " "
        }

        var length = 0
        var chars = [UniChar](repeating: 0, count: 8)
        keyboardGetUnicodeString(
            maxStringLength: chars.count,
            actualStringLength: &length,
            unicodeString: &chars
        )

        guard length > 0 else {
            return ""
        }

        return String(utf16CodeUnits: chars, count: length)
    }
}
