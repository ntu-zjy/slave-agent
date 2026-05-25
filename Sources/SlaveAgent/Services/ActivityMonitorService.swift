import AppKit
import CoreGraphics
import Foundation

final class ActivityMonitorService {
    private var timer: Timer?
    private var lastSignature: String?

    var isRunning: Bool {
        timer != nil
    }

    func start(
        interval: TimeInterval,
        settingsProvider: @escaping () -> AppSettings,
        eventHandler: @escaping (WorkEvent) -> Void
    ) {
        stop()
        sample(settings: settingsProvider(), eventHandler: eventHandler)
        timer = Timer.scheduledTimer(withTimeInterval: max(15, interval), repeats: true) { [weak self] _ in
            self?.sample(settings: settingsProvider(), eventHandler: eventHandler)
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        lastSignature = nil
    }

    private func sample(settings: AppSettings, eventHandler: @escaping (WorkEvent) -> Void) {
        guard let app = NSWorkspace.shared.frontmostApplication else {
            return
        }

        let appName = app.localizedName ?? "未知应用"
        let bundleID = app.bundleIdentifier ?? ""

        guard !PrivacyFilter.isBlacklisted(
            bundleID: bundleID,
            appName: appName,
            blacklist: settings.appBlacklist
        ) else {
            return
        }

        let title = frontmostWindowTitle(for: app.processIdentifier)
        let signature = [bundleID, appName, title ?? ""].joined(separator: "|")
        guard signature != lastSignature else {
            return
        }
        lastSignature = signature

        var text = "正在使用 \(appName)"
        if let title, !title.isEmpty {
            text += "：\(title)"
        }

        let event = WorkEvent(
            type: .activitySample,
            source: appName,
            text: text,
            metadata: [
                "bundle_id": bundleID,
                "window_title": title ?? "",
                "pid": "\(app.processIdentifier)"
            ]
        )
        eventHandler(event)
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
}
