import WidgetKit
import SwiftUI
import AppIntents
import AppKit

@available(macOS 26.0, *)
struct OpenQuickShareIntent: AppIntent {
    static var title: LocalizedStringResource = "Open Quick Share"
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult {
        if let url = URL(string: "quicksharemac://open") {
            NSWorkspace.shared.open(url)
        }
        return .result()
    }
}

@available(macOS 26.0, *)
struct ToggleQuickShareReceiverIntent: SetValueIntent {
    static var title: LocalizedStringResource = "Toggle Quick Share Visibility"

    @Parameter(title: "Visible")
    var value: Bool

    func perform() async throws -> some IntentResult {
        let defaults = UserDefaults(suiteName: "com.quicksharemac.shared")
        defaults?.set(value, forKey: "receiverEnabled")
        DistributedNotificationCenter.default().postNotificationName(
            NSNotification.Name("com.quicksharemac.toggleReceiver"),
            object: nil,
            userInfo: ["enabled": value],
            deliverImmediately: true
        )
        return .result()
    }
}

@available(macOS 26.0, *)
struct QuickShareValueProvider: ControlValueProvider {
    var previewValue: Bool { true }
    func currentValue() async throws -> Bool {
        let defaults = UserDefaults(suiteName: "com.quicksharemac.shared")
        if defaults?.object(forKey: "receiverEnabled") == nil { return true }
        return defaults?.bool(forKey: "receiverEnabled") ?? true
    }
}

@available(macOS 26.0, *)
struct QuickShareToggleControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(
            kind: "com.quicksharemac.control.toggle",
            provider: QuickShareValueProvider()
        ) { isVisible in
            ControlWidgetToggle(
                "Quick Share",
                isOn: isVisible,
                action: ToggleQuickShareReceiverIntent()
            ) { on in
                Label(on ? "Visible" : "Paused", systemImage: "arrow.up.arrow.down")
            }
        }
        .displayName("Quick Share")
        .description("Toggle Quick Share visibility for your Galaxy Z Fold 5.")
    }
}

@available(macOS 26.0, *)
struct QuickShareOpenControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.quicksharemac.control.open") {
            ControlWidgetButton(action: OpenQuickShareIntent()) {
                Label("Send via Quick Share", systemImage: "paperplane.fill")
            }
        }
        .displayName("Send via Quick Share")
        .description("Open Quick Share to send files to Android.")
    }
}

@main
struct QuickShareControlBundle: WidgetBundle {
    var body: some Widget {
        if #available(macOS 26.0, *) {
            QuickShareToggleControl()
            QuickShareOpenControl()
        }
    }
}
