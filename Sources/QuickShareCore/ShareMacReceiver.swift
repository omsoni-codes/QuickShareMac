import Foundation
import Network
import Darwin

public struct ShareMacControlPayload: Codable, Sendable {
    public struct FileEntry: Codable, Sendable {
        public let name: String
        public let size: Int64
    }
    public let sender: String
    public let ssid: String?
    public let password: String?
    public let port: Int
    public let files: [FileEntry]
}

public protocol ShareMacReceiverDelegate: AnyObject, Sendable {
    func shareMacDidReceiveRequest(sender: String, files: [ShareMacControlPayload.FileEntry], viaHotspot: Bool, respond: @escaping @Sendable (Bool) -> Void)
    func shareMacDidUpdateProgress(progress: Double, speedMBps: Double)
    func shareMacDidFinish(savedURLs: [URL], error: String?)
}

/// High-speed companion receiver for the ShareMac Android app (`_sharemac._tcp`).
/// Automatically joins the phone's 5 GHz LocalOnlyHotspot when provided, streams raw files
/// with zero compression, and lets macOS revert to the original Wi-Fi when the phone closes the hotspot.
public final class ShareMacReceiver: @unchecked Sendable {
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "com.quicksharemac.sharemac", qos: .userInitiated)
    private let deviceName: String
    public weak var delegate: ShareMacReceiverDelegate?

    public init(deviceName: String = Host.current().localizedName ?? "MacBook Air") {
        self.deviceName = deviceName
    }

    public func start() {
        stop()
        do {
            let tcp = NWProtocolTCP.Options()
            tcp.noDelay = true
            let params = NWParameters(tls: nil, tcp: tcp)
            params.serviceClass = .responsiveData
            let listener = try NWListener(using: params)

            let txt = NetService.data(fromTXTRecord: ["name": Data(deviceName.utf8)])
            listener.service = NWListener.Service(name: deviceName, type: "_sharemac._tcp", domain: "local.", txtRecord: txt)
            listener.newConnectionHandler = { [weak self] conn in
                self?.handleControlConnection(conn)
            }
            listener.start(queue: queue)
            self.listener = listener
        } catch {
            // Best-effort secondary listener
        }
    }

    public func stop() {
        listener?.cancel()
        listener = nil
    }

    private func handleControlConnection(_ conn: NWConnection) {
        Task {
            let controlTransport = NearbyConnectionTransport(connection: conn)
            do {
                try await controlTransport.start()
                let jsonData = try await controlTransport.receivePacket()
                let payload = try JSONDecoder().decode(ShareMacControlPayload.self, from: jsonData)
                let hasHotspot = !(payload.ssid ?? "").isEmpty && !(payload.password ?? "").isEmpty

                let accepted = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
                    delegate?.shareMacDidReceiveRequest(
                        sender: payload.sender,
                        files: payload.files,
                        viaHotspot: hasHotspot,
                        respond: { cont.resume(returning: $0) }
                    )
                }

                guard accepted else {
                    try? await controlTransport.sendPacket(Data("REJECT".utf8))
                    controlTransport.close()
                    return
                }

                // Determine data transport: either join 5 GHz LocalOnlyHotspot or use LAN IP
                var dataTransport: NearbyConnectionTransport?
                if hasHotspot, let ssid = payload.ssid, let password = payload.password {
                    try await controlTransport.sendPacket(Data("HOTSPOT_JOINING".utf8))
                    if let hotspotTransport = try? await connectToHotspot(ssid: ssid, password: password, port: payload.port) {
                        dataTransport = hotspotTransport
                    }
                }

                if dataTransport == nil {
                    // Fallback to direct LAN TCP connection to peer's remote IP + payload.port
                    if case let .hostPort(host, _) = conn.endpoint,
                       let nwPort = NWEndpoint.Port(rawValue: UInt16(payload.port)) {
                        let tcp = NWProtocolTCP.Options()
                        tcp.noDelay = true
                        let params = NWParameters(tls: nil, tcp: tcp)
                        params.serviceClass = .responsiveData
                        let lanConn = NWConnection(host: host, port: nwPort, using: params)
                        let lanTransport = NearbyConnectionTransport(connection: lanConn)
                        try await lanTransport.start()
                        dataTransport = lanTransport
                        try? await controlTransport.sendPacket(Data("LAN_READY".utf8))
                    }
                }

                guard let streamTransport = dataTransport else {
                    throw NSError(domain: "ShareMac", code: -1, userInfo: [NSLocalizedDescriptionKey: "Could not open data connection"])
                }

                let savedURLs = try await receiveFiles(from: streamTransport, expectedCount: payload.files.count, totalExpected: payload.files.reduce(0) { $0 + $1.size })
                try? await streamTransport.sendPacket(Data("DONE".utf8))
                streamTransport.close()
                try? await controlTransport.sendPacket(Data("DONE".utf8))
                controlTransport.close()
                delegate?.shareMacDidFinish(savedURLs: savedURLs, error: nil)
            } catch {
                controlTransport.close()
                delegate?.shareMacDidFinish(savedURLs: [], error: error.localizedDescription)
            }
        }
    }

    private func connectToHotspot(ssid: String, password: String, port: Int) async throws -> NearbyConnectionTransport {
        try await runNetworksetup(ssid: ssid, password: password)
        let deadline = Date().addingTimeInterval(10.0)
        var lastError: Error = HotspotUpgradeError.connectionTimedOut

        while Date() < deadline {
            if let gateway = currentEn0Gateway() ?? currentEn0SubnetGatewayGuess() {
                let tcp = NWProtocolTCP.Options()
                tcp.noDelay = true
                let params = NWParameters(tls: nil, tcp: tcp)
                params.serviceClass = .responsiveData
                if let nwPort = NWEndpoint.Port(rawValue: UInt16(port)) {
                    let conn = NWConnection(host: NWEndpoint.Host(gateway), port: nwPort, using: params)
                    let t = NearbyConnectionTransport(connection: conn)
                    do {
                        try await t.start()
                        return t
                    } catch {
                        t.close()
                        lastError = error
                    }
                }
            }
            try? await Task.sleep(nanoseconds: 350_000_000)
        }
        throw lastError
    }

    private func receiveFiles(from transport: NearbyConnectionTransport, expectedCount: Int, totalExpected: Int64) async throws -> [URL] {
        let downloadsDir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first!
        var saved: [URL] = []
        var totalReceived: Int64 = 0
        let startTime = Date()
        var lastUIUpdate = Date.distantPast

        for _ in 0..<expectedCount {
            let metaData = try await transport.receivePacket()
            guard metaData.count >= 8 else { break }
            let fileSize = metaData.prefix(8).withUnsafeBytes { Int64(bigEndian: $0.load(as: Int64.self)) }
            let fileName = String(data: metaData.dropFirst(8), encoding: .utf8) ?? "ShareMac_File"
            let destURL = uniqueDestinationURL(in: downloadsDir, fileName: fileName)
            FileManager.default.createFile(atPath: destURL.path, contents: nil)
            let fh = try FileHandle(forWritingTo: destURL)

            var remaining = fileSize
            while remaining > 0 {
                let chunk = try await transport.receivePacket()
                try fh.write(contentsOf: chunk)
                remaining -= Int64(chunk.count)
                totalReceived += Int64(chunk.count)

                let now = Date()
                if totalExpected > 0, (now.timeIntervalSince(lastUIUpdate) >= 0.08 || totalReceived >= totalExpected) {
                    lastUIUpdate = now
                    let elapsed = max(0.05, now.timeIntervalSince(startTime))
                    let speedMBps = (Double(totalReceived) / (1024.0 * 1024.0)) / elapsed
                    delegate?.shareMacDidUpdateProgress(progress: min(1.0, Double(totalReceived) / Double(totalExpected)), speedMBps: speedMBps)
                }
            }
            try fh.close()
            saved.append(destURL)
        }
        return saved
    }

    private func runNetworksetup(ssid: String, password: String) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/sbin/networksetup")
                proc.arguments = ["-setairportnetwork", "en0", ssid, password]
                do {
                    try proc.run()
                    proc.waitUntilExit()
                    if proc.terminationStatus == 0 {
                        cont.resume()
                    } else {
                        cont.resume(throwing: HotspotUpgradeError.wifiSwitchFailed("networksetup exit \(proc.terminationStatus)"))
                    }
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    private func currentEn0Gateway() -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/ipconfig")
        proc.arguments = ["getoption", "en0", "router"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        try? proc.run()
        proc.waitUntilExit()
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (out?.isEmpty == false) ? out : nil
    }

    private func currentEn0SubnetGatewayGuess() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let name = String(cString: ptr.pointee.ifa_name)
            guard name == "en0", let addr = ptr.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
            let ip = String(decoding: host.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
            let parts = ip.split(separator: ".")
            if parts.count == 4 {
                return "\(parts[0]).\(parts[1]).\(parts[2]).1"
            }
        }
        return nil
    }

    private func uniqueDestinationURL(in dir: URL, fileName: String) -> URL {
        let sanitized = (fileName as NSString).lastPathComponent
        var candidate = dir.appendingPathComponent(sanitized)
        let base = (sanitized as NSString).deletingPathExtension
        let ext = (sanitized as NSString).pathExtension
        var index = 1
        while FileManager.default.fileExists(atPath: candidate.path) {
            let newName = ext.isEmpty ? "\(base) (\(index))" : "\(base) (\(index)).\(ext)"
            candidate = dir.appendingPathComponent(newName)
            index += 1
        }
        return candidate
    }
}
