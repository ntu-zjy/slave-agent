import AppKit
import Darwin
import SwiftUI

@main
struct SlaveAgentApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var appModel = AppModel()

    init() {
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--dump-privacy-permissions") {
            AppDelegate.writePrivacyDiagnostics()
            Darwin.exit(0)
        }
    }

    var body: some Scene {
        WindowGroup("牛马 Agent", id: "main") {
            ContentView()
                .environmentObject(appModel)
                .environmentObject(appModel.eventStore)
                .environmentObject(appModel.settingsStore)
                .frame(minWidth: 980, minHeight: 640)
        }
        .commands {
            CommandGroup(after: .newItem) {
                Button("生成今日日报") {
                    appModel.generateDigest()
                }
                .keyboardShortcut("g", modifiers: [.command, .shift])

                Button("暂停/继续记录") {
                    if appModel.recordingState == .recording {
                        appModel.pauseRecording()
                    } else if appModel.recordingState == .paused {
                        appModel.resumeRecording()
                    }
                }
                .keyboardShortcut("p", modifiers: [.command, .shift])
            }
        }

        MenuBarExtra("牛马 Agent", systemImage: appModel.recordingState.systemImage) {
            MenuBarView()
                .environmentObject(appModel)
                .environmentObject(appModel.eventStore)
                .environmentObject(appModel.settingsStore)
        }
        .menuBarExtraStyle(.menu)

        Settings {
            SettingsView()
                .environmentObject(appModel)
                .environmentObject(appModel.settingsStore)
                .frame(width: 620, height: 520)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        let arguments = ProcessInfo.processInfo.arguments
        let isUtilityLaunch = arguments.contains { argument in
            argument.hasPrefix("--dump-")
                || argument.hasPrefix("--request-")
        }

        if let iconURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let icon = NSImage(contentsOf: iconURL) {
            NSApp.applicationIconImage = icon
        }

        if !isUtilityLaunch {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
        }

        if arguments.contains("--request-input-monitoring") || arguments.contains("--request-keyboard-permissions") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                _ = PrivacyPermissionService.requestInputMonitoringAccess()
            }
        }

        if arguments.contains("--request-accessibility") || arguments.contains("--request-keyboard-permissions") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                _ = PrivacyPermissionService.requestAccessibilityAccess()
            }
        }

        if arguments.contains("--dump-privacy-permissions") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                Self.writePrivacyDiagnostics()
                NSApp.terminate(nil)
            }
        }
    }

    static func writePrivacyDiagnostics() {
        let bundlePath = Bundle.main.bundleURL.path
        let output = (["bundlePath=\(bundlePath)"] + PrivacyPermissionService.diagnosticsLines())
            .joined(separator: "\n")
        let url = URL(fileURLWithPath: "/tmp/niuma-agent-permissions.txt")
        try? output.write(to: url, atomically: true, encoding: .utf8)
    }
}
