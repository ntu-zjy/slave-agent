import AVFoundation
import ApplicationServices
import CoreGraphics
import Foundation
import IOKit.hidsystem

enum PrivacyPermissionStatus: Equatable {
    case authorized
    case notDetermined
    case denied
    case restricted
    case unknown

    var isAuthorized: Bool {
        self == .authorized
    }

    var title: String {
        switch self {
        case .authorized:
            return "已授权"
        case .notDetermined:
            return "未请求"
        case .denied:
            return "未授权"
        case .restricted:
            return "受限制"
        case .unknown:
            return "未知"
        }
    }
}

struct PrivacyPermissionSnapshot: Equatable {
    var microphone: PrivacyPermissionStatus
    var inputMonitoring: PrivacyPermissionStatus
    var accessibility: PrivacyPermissionStatus
    var screenRecording: PrivacyPermissionStatus

    static let unknown = PrivacyPermissionSnapshot(
        microphone: .unknown,
        inputMonitoring: .unknown,
        accessibility: .unknown,
        screenRecording: .unknown
    )
}

enum PrivacyPermissionService {
    static func currentSnapshot() -> PrivacyPermissionSnapshot {
        PrivacyPermissionSnapshot(
            microphone: microphoneStatus(),
            inputMonitoring: inputMonitoringStatus(),
            accessibility: accessibilityStatus(),
            screenRecording: screenRecordingStatus()
        )
    }

    static func microphoneStatus() -> PrivacyPermissionStatus {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return .authorized
        case .notDetermined:
            return .notDetermined
        case .denied:
            return .denied
        case .restricted:
            return .restricted
        @unknown default:
            return .unknown
        }
    }

    static func requestMicrophoneAccess() async -> PrivacyPermissionStatus {
        let status = microphoneStatus()
        guard status == .notDetermined else {
            return status
        }

        let allowed = await withCheckedContinuation { continuation in
            AVCaptureDevice.requestAccess(for: .audio) { allowed in
                continuation.resume(returning: allowed)
            }
        }
        return allowed ? .authorized : microphoneStatus()
    }

    static func inputMonitoringStatus() -> PrivacyPermissionStatus {
        explicitInputMonitoringStatus()
    }

    static func requestInputMonitoringAccess() -> PrivacyPermissionStatus {
        if inputMonitoringStatus().isAuthorized {
            return .authorized
        }

        if CGRequestListenEventAccess() {
            return .authorized
        }

        if IOHIDRequestAccess(kIOHIDRequestTypeListenEvent) {
            return .authorized
        }

        return inputMonitoringStatus()
    }

    static func accessibilityStatus() -> PrivacyPermissionStatus {
        AXIsProcessTrusted() ? .authorized : .denied
    }

    static func requestAccessibilityAccess() -> PrivacyPermissionStatus {
        if AXIsProcessTrusted() {
            return .authorized
        }

        let options = [
            kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true
        ] as CFDictionary
        return AXIsProcessTrustedWithOptions(options) ? .authorized : accessibilityStatus()
    }

    private static func explicitInputMonitoringStatus() -> PrivacyPermissionStatus {
        if CGPreflightListenEventAccess() {
            return .authorized
        }

        switch IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) {
        case kIOHIDAccessTypeGranted:
            return .authorized
        case kIOHIDAccessTypeUnknown:
            return CGPreflightListenEventAccess() ? .authorized : .notDetermined
        default:
            return CGPreflightListenEventAccess() ? .authorized : .denied
        }
    }

    static func canCreateKeyboardEventTap() -> Bool {
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: { _, _, event, _ in
                Unmanaged.passUnretained(event)
            },
            userInfo: nil
        ) else {
            return false
        }

        CGEvent.tapEnable(tap: tap, enable: false)
        return true
    }

    static func diagnosticsLines() -> [String] {
        [
            "microphone=\(microphoneStatus().title)",
            "inputMonitoring=\(inputMonitoringStatus().title)",
            "inputMonitoringPreflight=\(CGPreflightListenEventAccess() ? "true" : "false")",
            "inputMonitoringIOHID=\(inputMonitoringIOHIDDescription())",
            "accessibility=\(accessibilityStatus().title)",
            "accessibilityTrusted=\(AXIsProcessTrusted() ? "true" : "false")",
            "keyboardEventTapAvailable=\(canCreateKeyboardEventTap() ? "true" : "false")",
            "screenRecording=\(screenRecordingStatus().title)"
        ]
    }

    private static func inputMonitoringIOHIDDescription() -> String {
        switch IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) {
        case kIOHIDAccessTypeGranted:
            return "granted"
        case kIOHIDAccessTypeDenied:
            return "denied"
        case kIOHIDAccessTypeUnknown:
            return "unknown"
        default:
            return "other"
        }
    }

    static func screenRecordingStatus() -> PrivacyPermissionStatus {
        CGPreflightScreenCaptureAccess() ? .authorized : .denied
    }

    static func requestScreenRecordingAccess() -> PrivacyPermissionStatus {
        if CGPreflightScreenCaptureAccess() {
            return .authorized
        }

        return CGRequestScreenCaptureAccess() ? .authorized : screenRecordingStatus()
    }
}
