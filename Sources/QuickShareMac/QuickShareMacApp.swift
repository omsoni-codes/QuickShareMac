import SwiftUI
import AppKit
import QuickShareCore

@MainActor
final class QuickShareAppDelegate: NSObject, NSApplicationDelegate, ObservableObject {
    let manager = QuickShareManager()
    private var activityToken: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.servicesProvider = self
        NSUpdateDynamicServices()

        // Prevent macOS App Nap from throttling mDNS / NWListener when no window is visible
        activityToken = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical],
            reason: "Quick Share background mDNS discovery and file transfer"
        )

        // Close initial auto-created window if launched in background (e.g., by Droppy or Login Item)
        DispatchQueue.main.async {
            for window in NSApp.windows {
                window.orderOut(nil)
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        let fileURLs = urls.filter { $0.isFileURL }
        if !fileURLs.isEmpty {
            manager.queueFilesToSend(fileURLs)
            showPopoverNearControlCenter()
            return
        }
        if urls.contains(where: { $0.scheme == "quicksharemac" }) {
            showPopoverNearControlCenter()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPopoverNearControlCenter()
        return true
    }

    private func showPopoverNearControlCenter() {
        manager.isSendWindowPresented = true
        NSApp.activate(ignoringOtherApps: true)
        for window in NSApp.windows {
            if let screen = NSScreen.main {
                let frame = screen.visibleFrame
                let x = frame.maxX - window.frame.width - 16
                let y = frame.maxY - window.frame.height - 12
                window.setFrameOrigin(NSPoint(x: x, y: y))
            }
            window.level = .floating
            window.makeKeyAndOrderFront(nil)
        }
    }

    @objc func sendFilesFromService(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard let items = pboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
              !items.isEmpty else {
            error.pointee = "No files found on pasteboard"
            return
        }
        manager.queueFilesToSend(items)
        showPopoverNearControlCenter()
    }
}

@main
struct QuickShareMacApp: App {
    @NSApplicationDelegateAdaptor(QuickShareAppDelegate.self) var appDelegate

    var body: some Scene {
        Window("Quick Share", id: "send-window") {
            SendFilesView(manager: appDelegate.manager)
                .background(.ultraThinMaterial)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
    }
}
