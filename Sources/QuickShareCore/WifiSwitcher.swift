import Foundation

public enum WifiSwitcherError: Error, LocalizedError {
    case missingHotspotSSID
    case switchFailed(String)

    public var errorDescription: String? {
        switch self {
        case .missingHotspotSSID: return "Enter your Z Fold 5 Hotspot SSID first"
        case .switchFailed(let msg): return "Wi-Fi switch failed: \(msg)"
        }
    }
}

/// Switches `en0` to the phone's Mobile Hotspot for direct Quick Share transfers
/// and automatically reverts to the user's regular Wi-Fi when the transfer finishes.
public enum WifiSwitcher {
    public static func connectToHotspot(ssid: String, password: String) async throws {
        let trimmed = ssid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw WifiSwitcherError.missingHotspotSSID }
        let args = password.isEmpty
            ? ["-setairportnetwork", "en0", trimmed]
            : ["-setairportnetwork", "en0", trimmed, password]
        try await runNetworksetup(args: args)
    }

    public static func revertToWifi(preferredSSID: String?, excludingHotspotSSID: String) async {
        let target: String?
        if let preferred = preferredSSID?.trimmingCharacters(in: .whitespacesAndNewlines), !preferred.isEmpty {
            target = preferred
        } else {
            target = await firstPreferredNetwork(excluding: excludingHotspotSSID)
        }
        guard let ssid = target else { return }
        try? await runNetworksetup(args: ["-setairportnetwork", "en0", ssid])
    }

    private static func firstPreferredNetwork(excluding hotspotSSID: String) async -> String? {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .utility).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/sbin/networksetup")
                proc.arguments = ["-listpreferredwirelessnetworks", "en0"]
                let pipe = Pipe()
                proc.standardOutput = pipe
                try? proc.run()
                proc.waitUntilExit()
                let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                let lines = out.components(separatedBy: .newlines)
                    .dropFirst() // skip "Preferred networks on en0:"
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty && $0 != hotspotSSID }
                cont.resume(returning: lines.first)
            }
        }
    }

    private static func runNetworksetup(args: [String]) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/sbin/networksetup")
                proc.arguments = args
                let pipe = Pipe()
                proc.standardOutput = pipe
                proc.standardError = pipe
                do {
                    try proc.run()
                    proc.waitUntilExit()
                    if proc.terminationStatus == 0 {
                        cont.resume()
                    } else {
                        let msg = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "Exit \(proc.terminationStatus)"
                        cont.resume(throwing: WifiSwitcherError.switchFailed(msg))
                    }
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }
}
