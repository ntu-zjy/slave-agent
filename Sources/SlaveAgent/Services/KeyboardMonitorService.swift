import AppKit
import ApplicationServices
import Carbon
import CoreGraphics
import Foundation

final class KeyboardMonitorService {
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var flushTimer: Timer?
    private var pendingTextSample: DispatchWorkItem?
    private var buffer = ""
    private var latestContext: KeyboardContext?
    private var latestTextSnapshot: FocusedTextSnapshot?
    private var lastSuppressedFallbackContextSignature: String?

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
            if !PrivacyPermissionService.inputMonitoringStatus().isAuthorized {
                errorHandler("键盘记录需要先开启输入监控。")
            } else {
                errorHandler("键盘记录还需要开启辅助功能，才能读取中文输入。")
            }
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
            errorHandler("键盘记录启动失败。请关闭再打开输入监控和辅助功能开关，然后重新打开 App。")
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
        pendingTextSample?.cancel()
        pendingTextSample = nil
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
        latestTextSnapshot = nil
        lastSuppressedFallbackContextSignature = nil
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
            latestTextSnapshot = nil
        }
        latestContext = context

        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        let text = event.keyboardText()

        guard PrivacyPermissionService.accessibilityStatus().isAuthorized else {
            appendFallbackText(text, keyCode: keyCode, context: context)
            return Unmanaged.passUnretained(event)
        }

        if latestTextSnapshot == nil {
            latestTextSnapshot = FocusedTextSnapshot.capture()
        }
        scheduleCommittedTextSample(context: context, fallbackText: text, keyCode: keyCode)

        return Unmanaged.passUnretained(event)
    }

    private func appendFallbackText(_ text: String, keyCode: Int64, context: KeyboardContext) {
        if KeyboardFallbackPolicy.shouldSuppressRawFallback(
            text: text,
            keyCode: keyCode,
            isLikelyCJKInputSource: KeyboardInputSource.isLikelyCJK()
        ) {
            if lastSuppressedFallbackContextSignature != context.signature {
                lastSuppressedFallbackContextSignature = context.signature
                errorHandler?("正在使用中文输入法；当前 App 没有暴露提交后的文本，已跳过原始拼音。")
            }
            return
        }

        if keyCode == 51 {
            if !buffer.isEmpty {
                buffer.removeLast()
            }
            return
        }

        guard !text.isEmpty else {
            return
        }

        appendCommittedText(text, context: context)
    }

    private func scheduleCommittedTextSample(context: KeyboardContext, fallbackText: String, keyCode: Int64) {
        pendingTextSample?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.captureCommittedTextChange(context: context, fallbackText: fallbackText, keyCode: keyCode)
        }
        pendingTextSample = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: workItem)
    }

    private func captureCommittedTextChange(context: KeyboardContext, fallbackText: String, keyCode: Int64) {
        guard latestContext?.signature == context.signature else {
            latestTextSnapshot = FocusedTextSnapshot.capture()
            return
        }

        guard let snapshot = FocusedTextSnapshot.capture() else {
            latestTextSnapshot = nil
            if KeyboardFallbackPolicy.shouldSuppressUnverifiedFallback(text: fallbackText, keyCode: keyCode) {
                if lastSuppressedFallbackContextSignature != context.signature {
                    lastSuppressedFallbackContextSignature = context.signature
                    errorHandler?("当前 App 没有暴露提交后的文字，已跳过未确认的键盘片段。")
                }
                return
            }
            appendFallbackText(fallbackText, keyCode: keyCode, context: context)
            return
        }

        if snapshot.hasMarkedText {
            return
        }

        guard let previous = latestTextSnapshot else {
            latestTextSnapshot = snapshot
            return
        }

        let diff = TextDiff.between(previous.text, snapshot.text)
        latestTextSnapshot = snapshot

        guard previous.isCompatible(with: snapshot, diff: diff) else {
            return
        }

        if !diff.inserted.isEmpty {
            guard let committedText = KeyboardFallbackPolicy.committedTextFromCompositionDiff(
                inserted: diff.inserted,
                keyCode: keyCode,
                isLikelyCJKInputSource: KeyboardInputSource.isLikelyCJK()
            ) else {
                if lastSuppressedFallbackContextSignature != context.signature {
                    lastSuppressedFallbackContextSignature = context.signature
                    errorHandler?("正在等中文输入法提交文字，已跳过拼音片段。")
                }
                return
            }
            appendCommittedText(committedText, context: context)
        } else if diff.removedCount > 0 {
            buffer.removeLast(min(buffer.count, diff.removedCount))
        } else if fallbackText == "\n" {
            appendCommittedText("\n", context: context)
        }
    }

    private func appendCommittedText(_ text: String, context: KeyboardContext) {
        if let latestContext, latestContext.signature != context.signature {
            flush()
        }
        latestContext = context
        buffer += text
        if buffer.count >= 180 || text.contains("\n") {
            flush()
        }
    }

    private func currentContext(settings: AppSettings) -> KeyboardContext? {
        guard let app = NSWorkspace.shared.frontmostApplication else {
            return nil
        }

        let appName = app.localizedName ?? "未知应用"
        let bundleID = app.bundleIdentifier ?? ""
        if let ownBundleID = Bundle.main.bundleIdentifier,
           !ownBundleID.isEmpty,
           ownBundleID == bundleID {
            return nil
        }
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
        PrivacyPermissionService.inputMonitoringStatus().isAuthorized
            && PrivacyPermissionService.accessibilityStatus().isAuthorized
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

private struct FocusedTextSnapshot {
    let processID: pid_t
    let signature: String
    let text: String
    let hasMarkedText: Bool

    static func capture() -> FocusedTextSnapshot? {
        guard AXIsProcessTrusted() else {
            return nil
        }

        let systemWide = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            systemWide,
            kAXFocusedUIElementAttribute as CFString,
            &focusedRef
        ) == .success,
            let focusedRef else {
            return nil
        }

        let focusedElement = focusedRef as! AXUIElement
        for element in candidateElements(around: focusedElement) {
            guard !isProtected(element),
                  let text = textValue(from: element) else {
                continue
            }
            return snapshot(from: element, text: text)
        }
        return nil
    }

    func isCompatible(with snapshot: FocusedTextSnapshot, diff: TextDiff) -> Bool {
        guard processID == snapshot.processID else {
            return false
        }
        if signature == snapshot.signature {
            return true
        }
        return diff.looksLikeSingleEdit
    }

    private static func snapshot(from element: AXUIElement, text: String) -> FocusedTextSnapshot {
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)

        let role = stringAttribute(kAXRoleAttribute as CFString, from: element) ?? ""
        let subrole = stringAttribute(kAXSubroleAttribute as CFString, from: element) ?? ""
        let identifier = stringAttribute(kAXIdentifierAttribute as CFString, from: element) ?? ""
        let title = stringAttribute(kAXTitleAttribute as CFString, from: element) ?? ""
        let description = stringAttribute(kAXDescriptionAttribute as CFString, from: element) ?? ""
        let frame = frameSignature(from: element)
        let signature = [
            String(pid),
            role,
            subrole,
            identifier,
            title,
            description,
            frame
        ].joined(separator: "|")

        return FocusedTextSnapshot(
            processID: pid,
            signature: signature,
            text: text,
            hasMarkedText: markedTextRangeLength(from: element) > 0
        )
    }

    private static func candidateElements(around focusedElement: AXUIElement) -> [AXUIElement] {
        var result: [AXUIElement] = []
        var seen = Set<String>()

        func append(_ element: AXUIElement) {
            let key = String(describing: Unmanaged.passUnretained(element).toOpaque())
            guard !seen.contains(key) else {
                return
            }
            seen.insert(key)
            result.append(element)
        }

        append(focusedElement)
        descendants(of: focusedElement, maxDepth: 4, limit: 80).forEach(append)

        var parent = parent(of: focusedElement)
        var levels = 0
        while let current = parent, levels < 4 {
            append(current)
            descendants(of: current, maxDepth: 2, limit: 80).forEach(append)
            parent = Self.parent(of: current)
            levels += 1
        }

        return result
    }

    private static func descendants(of element: AXUIElement, maxDepth: Int, limit: Int) -> [AXUIElement] {
        guard maxDepth > 0, limit > 0 else {
            return []
        }

        let directChildren = children(of: element)
        var result: [AXUIElement] = []
        for child in directChildren {
            guard result.count < limit else {
                break
            }
            result.append(child)
            let remaining = limit - result.count
            result.append(contentsOf: descendants(of: child, maxDepth: maxDepth - 1, limit: remaining))
        }
        return result
    }

    private static func children(of element: AXUIElement) -> [AXUIElement] {
        guard let value = copyAttribute(kAXChildrenAttribute as CFString, from: element) else {
            return []
        }
        return value as? [AXUIElement] ?? []
    }

    private static func parent(of element: AXUIElement) -> AXUIElement? {
        guard let value = copyAttribute(kAXParentAttribute as CFString, from: element),
              CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return nil
        }
        return (value as! AXUIElement)
    }

    private static func textValue(from element: AXUIElement) -> String? {
        if let value = copyAttribute(kAXValueAttribute as CFString, from: element) {
            if let string = value as? String {
                return string
            }
            if let attributed = value as? NSAttributedString {
                return attributed.string
            }
        }

        guard let countValue = copyAttribute(kAXNumberOfCharactersAttribute as CFString, from: element) as? NSNumber else {
            return nil
        }

        var range = CFRange(location: 0, length: countValue.intValue)
        guard let axRange = AXValueCreate(.cfRange, &range) else {
            return nil
        }

        var textRef: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXStringForRangeParameterizedAttribute as CFString,
            axRange,
            &textRef
        ) == .success else {
            return nil
        }

        return textRef as? String
    }

    private static func frameSignature(from element: AXUIElement) -> String {
        guard let positionValue = copyAttribute(kAXPositionAttribute as CFString, from: element),
              let sizeValue = copyAttribute(kAXSizeAttribute as CFString, from: element) else {
            return ""
        }
        guard CFGetTypeID(positionValue) == AXValueGetTypeID(),
              CFGetTypeID(sizeValue) == AXValueGetTypeID() else {
            return ""
        }

        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(positionValue as! AXValue, .cgPoint, &point),
              AXValueGetValue(sizeValue as! AXValue, .cgSize, &size) else {
            return ""
        }

        return "\(Int(point.x)),\(Int(point.y)),\(Int(size.width)),\(Int(size.height))"
    }

    private static func markedTextRangeLength(from element: AXUIElement) -> Int {
        guard let value = copyAttribute("AXMarkedTextRange" as CFString, from: element),
              CFGetTypeID(value) == AXValueGetTypeID() else {
            return 0
        }

        var range = CFRange()
        guard AXValueGetValue(value as! AXValue, .cfRange, &range) else {
            return 0
        }
        return range.length
    }

    private static func isProtected(_ element: AXUIElement) -> Bool {
        if let protected = copyAttribute("AXProtectedContent" as CFString, from: element) as? Bool,
           protected {
            return true
        }

        let role = stringAttribute(kAXRoleAttribute as CFString, from: element) ?? ""
        let subrole = stringAttribute(kAXSubroleAttribute as CFString, from: element) ?? ""
        return [role, subrole].contains { value in
            value.localizedCaseInsensitiveContains("secure")
        }
    }

    private static func stringAttribute(_ attribute: CFString, from element: AXUIElement) -> String? {
        copyAttribute(attribute, from: element) as? String
    }

    private static func copyAttribute(_ attribute: CFString, from element: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success else {
            return nil
        }
        return value
    }
}

struct TextDiff {
    let inserted: String
    let removedCount: Int

    var looksLikeSingleEdit: Bool {
        inserted.count <= 500 && removedCount <= 500
    }

    static func between(_ oldText: String, _ newText: String) -> TextDiff {
        guard oldText != newText else {
            return TextDiff(inserted: "", removedCount: 0)
        }

        let oldCharacters = Array(oldText)
        let newCharacters = Array(newText)
        var prefix = 0

        while prefix < oldCharacters.count,
              prefix < newCharacters.count,
              oldCharacters[prefix] == newCharacters[prefix] {
            prefix += 1
        }

        var suffix = 0
        while suffix < oldCharacters.count - prefix,
              suffix < newCharacters.count - prefix,
              oldCharacters[oldCharacters.count - 1 - suffix] == newCharacters[newCharacters.count - 1 - suffix] {
            suffix += 1
        }

        let insertedEnd = newCharacters.count - suffix
        let inserted = prefix < insertedEnd
            ? String(newCharacters[prefix..<insertedEnd])
            : ""
        let removedCount = max(0, oldCharacters.count - prefix - suffix)

        return TextDiff(inserted: inserted, removedCount: removedCount)
    }
}

enum KeyboardFallbackPolicy {
    static func committedTextFromCompositionDiff(
        inserted: String,
        keyCode: Int64,
        isLikelyCJKInputSource: Bool
    ) -> String? {
        guard isLikelyCJKInputSource,
              keyCode != 51,
              !inserted.isEmpty else {
            return inserted
        }

        if isPrintableASCII(inserted) {
            return nil
        }

        let cleaned = removingLikelyLowercaseComposition(from: inserted)
        return cleaned.isEmpty ? nil : cleaned
    }

    static func shouldSuppressCompositionDiff(inserted: String, keyCode: Int64, isLikelyCJKInputSource: Bool) -> Bool {
        committedTextFromCompositionDiff(
            inserted: inserted,
            keyCode: keyCode,
            isLikelyCJKInputSource: isLikelyCJKInputSource
        ) == nil
    }

    static func shouldSuppressUnverifiedFallback(text: String, keyCode: Int64) -> Bool {
        guard keyCode != 51,
              !text.isEmpty else {
            return false
        }

        return isPrintableASCII(text)
    }

    static func shouldSuppressRawFallback(text: String, keyCode: Int64, isLikelyCJKInputSource: Bool) -> Bool {
        guard isLikelyCJKInputSource,
              !text.isEmpty,
              keyCode != 51 else {
            return false
        }

        return isPrintableASCII(text)
    }

    private static func isPrintableASCII(_ text: String) -> Bool {
        text.unicodeScalars.allSatisfy { scalar in
            scalar.value >= 32 && scalar.value <= 126
        }
    }

    private static func removingLikelyLowercaseComposition(from text: String) -> String {
        var result = ""
        var asciiRun = ""

        func flushRun() {
            guard !asciiRun.isEmpty else {
                return
            }
            if !containsLowercaseLetter(asciiRun) {
                result += asciiRun
            }
            asciiRun = ""
        }

        for scalar in text.unicodeScalars {
            if scalar.value >= 32 && scalar.value <= 126 {
                asciiRun.unicodeScalars.append(scalar)
            } else {
                flushRun()
                result.unicodeScalars.append(scalar)
            }
        }
        flushRun()
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func containsLowercaseLetter(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            scalar.value >= 97 && scalar.value <= 122
        }
    }
}

private enum KeyboardInputSource {
    static func isLikelyCJK() -> Bool {
        guard let inputSource = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else {
            return false
        }

        let languages = stringArrayProperty(kTISPropertyInputSourceLanguages, from: inputSource)
        if languages.contains(where: isCJKLanguageIdentifier) {
            return true
        }

        let sourceID = stringProperty(kTISPropertyInputSourceID, from: inputSource) ?? ""
        let bundleID = stringProperty(kTISPropertyBundleID, from: inputSource) ?? ""
        return [sourceID, bundleID].contains { value in
            let lowercased = value.lowercased()
            return lowercased.contains("chinese")
                || lowercased.contains("pinyin")
                || lowercased.contains("scim")
                || lowercased.contains("itabc")
                || lowercased.contains("zh")
                || lowercased.contains("japanese")
                || lowercased.contains("korean")
        }
    }

    private static func isCJKLanguageIdentifier(_ language: String) -> Bool {
        let lowercased = language.lowercased()
        return lowercased.hasPrefix("zh")
            || lowercased.hasPrefix("ja")
            || lowercased.hasPrefix("ko")
    }

    private static func stringProperty(_ property: CFString, from inputSource: TISInputSource) -> String? {
        guard let raw = TISGetInputSourceProperty(inputSource, property) else {
            return nil
        }
        return Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
    }

    private static func stringArrayProperty(_ property: CFString, from inputSource: TISInputSource) -> [String] {
        guard let raw = TISGetInputSourceProperty(inputSource, property) else {
            return []
        }
        return Unmanaged<CFArray>.fromOpaque(raw).takeUnretainedValue() as? [String] ?? []
    }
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
