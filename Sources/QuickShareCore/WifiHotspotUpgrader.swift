import Foundation
import Network

public enum HotspotUpgradeError: Error, LocalizedError {
    case wifiSwitchFailed(String)
    case missingEndpointAddress
    case connectionTimedOut

    public var errorDescription: String? {
        switch self {
        case .wifiSwitchFailed(let msg): return "Failed to join Wi-Fi hotspot: \(msg)"
        case .missingEndpointAddress: return "Hotspot credentials missing IP/port"
        case .connectionTimedOut: return "Timed out connecting to phone's Wi-Fi hotspot"
        }
    }
}

/// Joins a peer's temporary Nearby Connections Wi-Fi Hotspot (`DIRECT-...`) via `networksetup`
/// and establishes an upgraded high-speed TCP transport.
public enum WifiHotspotUpgrader {
    public static func connect(
        credentials: BandwidthUpgradeNegotiationFrame.WifiHotspotCredentials,
        localEndpointID: String,
        supportsAck: Bool
    ) async throws -> NearbyConnectionTransport {
        try await joinWifi(ssid: credentials.ssid, password: credentials.password)

        let target = resolveHostAndPort(from: credentials)
        guard let host = target.host, target.port > 0 else {
            throw HotspotUpgradeError.missingEndpointAddress
        }

        // Wait briefly for DHCP/interface routing to settle after Wi-Fi association, retrying TCP connect.
        let deadline = Date().addingTimeInterval(8.0)
        var lastError: Error = HotspotUpgradeError.connectionTimedOut

        while Date() < deadline {
            let tcpOptions = NWProtocolTCP.Options()
            tcpOptions.noDelay = true
            let params = NWParameters(tls: nil, tcp: tcpOptions)
            params.serviceClass = .responsiveData
            let nwHost = NWEndpoint.Host(host)
            guard let nwPort = NWEndpoint.Port(rawValue: UInt16(target.port)) else {
                throw HotspotUpgradeError.missingEndpointAddress
            }
            let conn = NWConnection(host: nwHost, port: nwPort, using: params)
            let transport = NearbyConnectionTransport(connection: conn)
            do {
                try await transport.start()
                let intro = OfflineFrame(v1: V1Frame(
                    type: .bandwidthUpgradeNegotiation,
                    bandwidthUpgradeNegotiation: BandwidthUpgradeNegotiationFrame(
                        eventType: .clientIntroduction,
                        clientIntroduction: .init(endpointID: localEndpointID, supportsDisablingEncryption: false)
                    )
                ))
                try await transport.sendPacket(intro.encoded())

                if supportsAck {
                    _ = try await transport.receivePacket()
                }
                return transport
            } catch {
                transport.close()
                lastError = error
                try? await Task.sleep(nanoseconds: 350_000_000)
            }
        }
        throw lastError
    }

    private static func resolveHostAndPort(from creds: BandwidthUpgradeNegotiationFrame.WifiHotspotCredentials) -> (host: String?, port: Int32) {
        if let firstV4 = creds.addressCandidates.first(where: { $0.ipv4String != nil }),
           let ip = firstV4.ipv4String {
            return (ip, firstV4.port > 0 ? firstV4.port : creds.port)
        }
        if !creds.gateway.isEmpty && creds.gateway != "0.0.0.0" {
            return (creds.gateway, creds.port)
        }
        return (nil, 0)
    }

    private static func joinWifi(ssid: String, password: String) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/sbin/networksetup")
                proc.arguments = ["-setairportnetwork", "en0", ssid, password]
                let errPipe = Pipe()
                proc.standardError = errPipe
                proc.standardOutput = errPipe
                do {
                    try proc.run()
                    proc.waitUntilExit()
                    if proc.terminationStatus == 0 {
                        cont.resume()
                    } else {
                        let data = errPipe.fileHandleForReading.readDataToEndOfFile()
                        let msg = String(data: data, encoding: .utf8) ?? "Exit code \(proc.terminationStatus)"
                        cont.resume(throwing: HotspotUpgradeError.wifiSwitchFailed(msg.trimmingCharacters(in: .whitespacesAndNewlines)))
                    }
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }
}
