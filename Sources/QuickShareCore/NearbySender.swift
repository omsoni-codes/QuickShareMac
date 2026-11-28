import Foundation
import Network
import UniformTypeIdentifiers

public struct DiscoveredPeer: Identifiable, Hashable, Sendable {
    public let id: String // mDNS instance name
    public let endpointID: String
    public let name: String
    public let deviceType: NearbyDeviceType
    public let endpoint: NWEndpoint

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    public static func == (lhs: DiscoveredPeer, rhs: DiscoveredPeer) -> Bool {
        lhs.id == rhs.id
    }
}

public protocol NearbySenderDelegate: AnyObject, Sendable {
    func senderDidUpdatePeers(_ peers: [DiscoveredPeer])
    func senderDidUpdateStatus(_ status: String, progress: Double?, pinCode: String?)
    func senderDidFinish(error: String?)
}

/// Discovers Quick Share / Nearby Share receivers on the local network (e.g. Galaxy Z Fold 5)
/// and sends files using the Nearby Connections + UKEY2 + Quick Share protocol.
public final class NearbySender: @unchecked Sendable {
    private var browser: NWBrowser?
    private let queue = DispatchQueue(label: "com.quicksharemac.sender", qos: .userInitiated)
    private let deviceName: String
    private let localEndpointID: String
    public var excludedEndpointIDProvider: (@Sendable () -> String)?
    private var peersByID: [String: DiscoveredPeer] = [:]
    private let transferLock = NSLock()
    private var activeTransport: NearbyConnectionTransport?
    private var activeSendTask: Task<Void, Never>?
    private var userCancelled = false
    public weak var delegate: NearbySenderDelegate?

    public func cancelCurrentTransfer() {
        let (task, transport) = transferLock.withLock {
            userCancelled = true
            return (activeSendTask, activeTransport)
        }
        task?.cancel()
        transport?.close()
    }

    public init(deviceName: String = Host.current().localizedName ?? "MacBook Air") {
        self.deviceName = deviceName
        self.localEndpointID = NearbyServiceIdentifier.randomEndpointID()
    }

    public func startBrowsing() {
        stopBrowsing()
        let params = NWParameters.tcp
        params.includePeerToPeer = true
        let descriptor = NWBrowser.Descriptor.bonjourWithTXTRecord(type: NearbyServiceIdentifier.bonjourType, domain: "local.")
        let browser = NWBrowser(for: descriptor, using: params)

        browser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self else { return }
            var updated: [String: DiscoveredPeer] = [:]
            for result in results {
                guard case let .service(name, _, _, _) = result.endpoint else { continue }
                let epID = NearbyServiceIdentifier.parseEndpointID(fromMDNSServiceName: name) ?? name
                // Skip ourselves (both sender and local receiver endpoint IDs)
                if epID == self.localEndpointID || epID == self.excludedEndpointIDProvider?() { continue }

                var displayName = "Android Device"
                var devType: NearbyDeviceType = .phone
                if case let .bonjour(txt) = result.metadata,
                   let nStr = txt["n"],
                   let info = EndpointInfo.decode(fromBase64URL: nStr) {
                    if let dName = info.deviceName, !dName.isEmpty {
                        displayName = dName
                    }
                    devType = info.deviceType
                }
                updated[name] = DiscoveredPeer(id: name, endpointID: epID, name: displayName, deviceType: devType, endpoint: result.endpoint)
            }
            self.peersByID = updated
            self.delegate?.senderDidUpdatePeers(Array(updated.values).sorted { $0.name < $1.name })
        }

        browser.start(queue: queue)
        self.browser = browser
    }

    public func stopBrowsing() {
        browser?.cancel()
        browser = nil
        peersByID.removeAll()
        delegate?.senderDidUpdatePeers([])
    }

    private func qsLog(_ msg: String) {
        let line = "[\(ISO8601DateFormatter().string(from: Date()))] \(msg)\n"
        let url = URL(fileURLWithPath: "/tmp/quicksharemac-send.log")
        if let data = line.data(using: .utf8) {
            if FileManager.default.fileExists(atPath: url.path),
               let fh = try? FileHandle(forWritingTo: url) {
                _ = try? fh.seekToEnd()
                try? fh.write(contentsOf: data)
                try? fh.close()
            } else {
                try? data.write(to: url)
            }
        }
    }

    public func sendFiles(_ fileURLs: [URL], to peer: DiscoveredPeer) {
        qsLog("Starting sendFiles (\(fileURLs.count) files) to \(peer.name) [\(peer.endpointID)]")
        let task = Task { [weak self] in
            guard let self else { return }
            let tcpOptions = NWProtocolTCP.Options()
            tcpOptions.noDelay = true
            let params = NWParameters(tls: nil, tcp: tcpOptions)
            params.includePeerToPeer = true
            params.serviceClass = .responsiveData
            let connection = NWConnection(to: peer.endpoint, using: params)
            let transport = NearbyConnectionTransport(connection: connection)
            self.transferLock.withLock {
                self.userCancelled = false
                self.activeTransport = transport
            }

            do {
                delegate?.senderDidUpdateStatus("Connecting to \(peer.name)…", progress: nil, pinCode: nil)
                try await transport.start()
                qsLog("Transport connected")

                // 1. Send ConnectionRequest
                let localInfo = EndpointInfo(deviceType: .laptop, deviceName: deviceName).serialized()
                let connReq = OfflineFrame(v1: V1Frame(
                    type: .connectionRequest,
                    connectionRequest: ConnectionRequestFrame(
                        endpointID: localEndpointID,
                        endpointName: deviceName,
                        mediums: [5], // WIFI_LAN
                        endpointInfo: localInfo
                    )
                ))
                try await transport.sendPacket(connReq.encoded())
                qsLog("Sent ConnectionRequest")

                // 2. UKEY2 Client Handshake
                let ukey = UKEY2Session(role: .client)
                try await transport.sendPacket(ukey.makeClientInit())
                let serverInitRaw = try await transport.receivePacket()
                let clientFinishRaw = try ukey.handleServerInitAndMakeClientFinish(serverInitRaw)
                try await transport.sendPacket(clientFinishRaw)
                qsLog("UKEY2 established, PIN: \(ukey.pinCode)")

                delegate?.senderDidUpdateStatus("Waiting for \(peer.name) to accept…", progress: nil, pinCode: ukey.pinCode)

                // 3. Nearby Connections ConnectionResponse (plaintext: send ours first, then receive peer's)
                let myResp = OfflineFrame(v1: V1Frame(type: .connectionResponse, connectionResponse: ConnectionResponseFrame(status: 0, response: .accept)))
                try await transport.sendPacket(myResp.encoded())

                let peerRespRaw = try await transport.receivePacket()
                let peerResp = try OfflineFrame(decoding: peerRespRaw)
                if peerResp.v1?.connectionResponse?.response == .reject {
                    throw NSError(domain: "NearbySender", code: 1, userInfo: [NSLocalizedDescriptionKey: "Connection rejected by peer"])
                }
                qsLog("Exchanged ConnectionResponse(accept)")

                // 4. Send PairedKeyEncryption (6-byte secretIDHash, 72-byte signedData)
                var secretHash = [UInt8](repeating: 0, count: 6)
                var signed = [UInt8](repeating: 0, count: 72)
                _ = SecRandomCopyBytes(kSecRandomDefault, 6, &secretHash)
                _ = SecRandomCopyBytes(kSecRandomDefault, 72, &signed)
                let pke = SharingFrame(v1: SharingV1Frame(
                    type: .pairedKeyEncryption,
                    pairedKeyEncryption: PairedKeyEncryptionFrame(signedData: Data(signed), secretIDHash: Data(secretHash))
                ))
                try await sendBytesPayload(pke.encoded(), transport: transport, ukey: ukey)
                qsLog("Sent PairedKeyEncryption")

                // Wait for peer's PairedKeyEncryption -> reply PairedKeyResult(unable) -> wait for peer's PairedKeyResult
                var receivedPeerPKE = false
                var receivedPeerPKR = false
                var bytesBuffers: [Int64: Data] = [:]

                while !(receivedPeerPKE && receivedPeerPKR) {
                    let pkt = try await transport.receivePacket()
                    let frame = try ukey.decryptFrame(pkt)
                    if frame.v1?.type == .keepAlive {
                        let ack = OfflineFrame(v1: V1Frame(type: .keepAlive, keepAlive: KeepAliveFrame(ack: true)))
                        try await transport.sendPacket(try ukey.encryptFrame(ack))
                        continue
                    }
                    if frame.v1?.type == .disconnection {
                        throw NSError(domain: "NearbySender", code: 2, userInfo: [NSLocalizedDescriptionKey: "Peer disconnected during pairing"])
                    }
                    if frame.v1?.type == .payloadTransfer,
                       let pt = frame.v1?.payloadTransfer,
                       let header = pt.payloadHeader,
                       let chunk = pt.payloadChunk {
                        var buf = bytesBuffers[header.id] ?? Data()
                        buf.append(chunk.body)
                        bytesBuffers[header.id] = buf
                        if (chunk.flags & 1) != 0 {
                            bytesBuffers.removeValue(forKey: header.id)
                            let sharing = try SharingFrame(decoding: buf)
                            qsLog("Pre-intro SharingFrame: \(String(describing: sharing.v1?.type))")
                            if sharing.v1?.type == .pairedKeyEncryption {
                                receivedPeerPKE = true
                                let pkr = SharingFrame(v1: SharingV1Frame(type: .pairedKeyResult, pairedKeyResult: PairedKeyResultFrame(status: .unable, osType: 4)))
                                try await sendBytesPayload(pkr.encoded(), transport: transport, ukey: ukey)
                                qsLog("Sent PairedKeyResult(unable)")
                            } else if sharing.v1?.type == .pairedKeyResult {
                                receivedPeerPKR = true
                            } else if sharing.v1?.type == .cancel {
                                throw NSError(domain: "NearbySender", code: 3, userInfo: [NSLocalizedDescriptionKey: "Peer canceled transfer"])
                            }
                        }
                    }
                }

                // 5. Build & send IntroductionFrame
                var fileMetas: [FileMetadata] = []
                var payloadMap: [(payloadID: Int64, url: URL, size: Int64)] = []
                for url in fileURLs {
                    let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
                    let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
                    let payloadID = Int64.random(in: 1...Int64.max)
                    let attachmentID = Int64.random(in: 1...Int64.max)
                    let mime = mimeType(for: url)
                    let fType = fileType(for: mime)
                    fileMetas.append(FileMetadata(
                        name: url.lastPathComponent,
                        type: fType,
                        payloadID: payloadID,
                        size: size,
                        mimeType: mime,
                        id: attachmentID
                    ))
                    payloadMap.append((payloadID, url, size))
                }

                let intro = SharingFrame(v1: SharingV1Frame(
                    type: .introduction,
                    introduction: IntroductionFrame(fileMetadata: fileMetas, startTransfer: true, useCase: 1)
                ))
                try await sendBytesPayload(intro.encoded(), transport: transport, ukey: ukey)
                qsLog("Sent IntroductionFrame (\(fileMetas.count) files)")

                // 6. Wait for SharingConnectionResponseFrame(.accept)
                var accepted = false
                while !accepted {
                    let pkt = try await transport.receivePacket()
                    let frame = try ukey.decryptFrame(pkt)
                    if frame.v1?.type == .keepAlive {
                        let ack = OfflineFrame(v1: V1Frame(type: .keepAlive, keepAlive: KeepAliveFrame(ack: true)))
                        try await transport.sendPacket(try ukey.encryptFrame(ack))
                        continue
                    }
                    if frame.v1?.type == .disconnection {
                        throw NSError(domain: "NearbySender", code: 2, userInfo: [NSLocalizedDescriptionKey: "Peer disconnected"])
                    }
                    if frame.v1?.type == .payloadTransfer,
                       let pt = frame.v1?.payloadTransfer,
                       let header = pt.payloadHeader,
                       let chunk = pt.payloadChunk {
                        var buf = bytesBuffers[header.id] ?? Data()
                        buf.append(chunk.body)
                        bytesBuffers[header.id] = buf
                        if (chunk.flags & 1) != 0 {
                            bytesBuffers.removeValue(forKey: header.id)
                            let sharing = try SharingFrame(decoding: buf)
                            qsLog("Post-intro SharingFrame: \(String(describing: sharing.v1?.type))")
                            if sharing.v1?.type == .response {
                                let status = sharing.v1?.connectionResponse?.status ?? .unknown
                                if status == .accept {
                                    accepted = true
                                } else {
                                    throw NSError(domain: "NearbySender", code: 3, userInfo: [NSLocalizedDescriptionKey: "\(peer.name) declined the transfer"])
                                }
                            } else if sharing.v1?.type == .cancel {
                                throw NSError(domain: "NearbySender", code: 3, userInfo: [NSLocalizedDescriptionKey: "\(peer.name) canceled the transfer"])
                            }
                        }
                    }
                }

                // 7. Stream file chunks (512 KB max chunk size, adaptive 8–16 chunk TCP pipeline by total size)
                let totalBytes = payloadMap.reduce(Int64(0)) { $0 + $1.size }
                var sentBytes: Int64 = 0
                let chunkSize = 512 * 1024
                let pipelineDepth: Int = {
                    if totalBytes >= 100 * 1024 * 1024 { return 16 }
                    if totalBytes >= 20 * 1024 * 1024 { return 12 }
                    return 8
                }()
                var lastProgressUpdate = Date.distantPast
                let gate = SendPipelineGate(limit: pipelineDepth)

                delegate?.senderDidUpdateStatus("Sending to \(peer.name)…", progress: 0.0, pinCode: ukey.pinCode)
                qsLog("Streaming \(totalBytes) bytes to \(peer.name)")

                for item in payloadMap {
                    let fh = try FileHandle(forReadingFrom: item.url)
                    defer { try? fh.close() }
                    var offset: Int64 = 0
                    while true {
                        let data = fh.readData(ofLength: chunkSize)
                        if data.isEmpty { break }
                        let header = PayloadTransferFrame.PayloadHeader(
                            id: item.payloadID,
                            type: .file,
                            totalSize: item.size,
                            fileName: item.url.lastPathComponent
                        )
                        let chunk = PayloadTransferFrame.PayloadChunk(
                            flags: 0,
                            offset: offset,
                            body: data
                        )
                        let ptFrame = OfflineFrame(v1: V1Frame(
                            type: .payloadTransfer,
                            payloadTransfer: PayloadTransferFrame(packetType: .data, payloadHeader: header, payloadChunk: chunk)
                        ))
                        try await transport.sendPacketPipelined(try ukey.encryptFrame(ptFrame), gate: gate)
                        offset += Int64(data.count)
                        sentBytes += Int64(data.count)
                        if totalBytes > 0 {
                            let now = Date()
                            if now.timeIntervalSince(lastProgressUpdate) >= 0.08 || sentBytes >= totalBytes {
                                lastProgressUpdate = now
                                delegate?.senderDidUpdateStatus("Sending to \(peer.name)…", progress: min(1.0, Double(sentBytes) / Double(totalBytes)), pinCode: ukey.pinCode)
                            }
                        }
                    }
                    let header = PayloadTransferFrame.PayloadHeader(
                        id: item.payloadID,
                        type: .file,
                        totalSize: item.size,
                        fileName: item.url.lastPathComponent
                    )
                    let lastChunk = PayloadTransferFrame.PayloadChunk(flags: 1, offset: offset, body: Data())
                    let lastFrame = OfflineFrame(v1: V1Frame(
                        type: .payloadTransfer,
                        payloadTransfer: PayloadTransferFrame(packetType: .data, payloadHeader: header, payloadChunk: lastChunk)
                    ))
                    try await transport.sendPacketPipelined(try ukey.encryptFrame(lastFrame), gate: gate)
                }
                try await gate.drain()

                // Give peer a moment to flush the final chunk before sending Disconnection
                try? await Task.sleep(nanoseconds: 1_200_000_000)

                let disconnect = OfflineFrame(v1: V1Frame(type: .disconnection, disconnection: DisconnectionFrame(requestSafeToDisconnect: true, ackSafeToDisconnect: false)))
                try? await transport.sendPacket(try ukey.encryptFrame(disconnect))
                transport.close()
                self.transferLock.withLock {
                    self.activeTransport = nil
                    self.activeSendTask = nil
                }
                qsLog("Transfer completed successfully")
                delegate?.senderDidFinish(error: nil)
            } catch {
                qsLog("ERROR: \(error)")
                transport.close()
                let cancelled = self.transferLock.withLock {
                    let c = self.userCancelled
                    self.activeTransport = nil
                    self.activeSendTask = nil
                    return c
                }
                delegate?.senderDidFinish(error: cancelled ? "Transfer cancelled" : error.localizedDescription)
            }
        }
        transferLock.withLock {
            activeSendTask = task
        }
    }

    private func sendBytesPayload(_ data: Data, transport: NearbyConnectionTransport, ukey: UKEY2Session) async throws {
        let payloadID = Int64.random(in: 1...Int64.max)
        let header = PayloadTransferFrame.PayloadHeader(id: payloadID, type: .bytes, totalSize: Int64(data.count))
        let dataChunk = PayloadTransferFrame.PayloadChunk(flags: 0, offset: 0, body: data)
        let dataFrame = OfflineFrame(v1: V1Frame(type: .payloadTransfer, payloadTransfer: PayloadTransferFrame(packetType: .data, payloadHeader: header, payloadChunk: dataChunk)))
        try await transport.sendPacket(try ukey.encryptFrame(dataFrame))

        let lastChunk = PayloadTransferFrame.PayloadChunk(flags: 1, offset: Int64(data.count), body: Data())
        let lastFrame = OfflineFrame(v1: V1Frame(type: .payloadTransfer, payloadTransfer: PayloadTransferFrame(packetType: .data, payloadHeader: header, payloadChunk: lastChunk)))
        try await transport.sendPacket(try ukey.encryptFrame(lastFrame))
    }

    private func mimeType(for url: URL) -> String {
        if let utType = UTType(filenameExtension: url.pathExtension),
           let mime = utType.preferredMIMEType {
            return mime
        }
        return "application/octet-stream"
    }

    private func fileType(for mime: String) -> FileMetadata.FileType {
        if mime.hasPrefix("image/") { return .image }
        if mime.hasPrefix("video/") { return .video }
        if mime.hasPrefix("audio/") { return .audio }
        if mime == "application/vnd.android.package-archive" { return .androidApp }
        if mime.hasPrefix("text/") || mime == "application/pdf" { return .document }
        return .unknown
    }
}
