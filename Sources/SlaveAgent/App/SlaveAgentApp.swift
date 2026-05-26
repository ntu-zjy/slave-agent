import AppKit
import SwiftUI

@main
struct SlaveAgentApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var appModel = AppModel()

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
        if let iconURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let icon = NSImage(contentsOf: iconURL) {
            NSApp.applicationIconImage = icon
        }

        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)

        if ProcessInfo.processInfo.arguments.contains("--request-input-monitoring") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                _ = PrivacyPermissionService.requestInputMonitoringAccess()
            }
        }

        if ProcessInfo.processInfo.arguments.contains("--dump-privacy-permissions") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                let snapshot = PrivacyPermissionService.currentSnapshot()
                let output = [
                    "microphone=\(snapshot.microphone.title)",
                    "inputMonitoring=\(snapshot.inputMonitoring.title)",
                    "accessibility=\(snapshot.accessibility.title)",
                    "screenRecording=\(snapshot.screenRecording.title)"
                ].joined(separator: "\n")
                let url = URL(fileURLWithPath: "/tmp/niuma-agent-permissions.txt")
                try? output.write(to: url, atomically: true, encoding: .utf8)
                NSApp.terminate(nil)
            }
        }
    }
}
