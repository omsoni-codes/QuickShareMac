import Foundation
import Network

public struct IncomingFileSummary: Identifiable, Sendable {
    public let id: Int64
    public let name: String
    public let size: Int64
    public let payloadID: Int64
    public let mimeType: String
}

public struct IncomingTransferRequest: Identifiable, Sendable {
    public let id = UUID()
    public let senderName: String
    public let pinCode: String
    public let files: [IncomingFileSummary]
    public let textItems: [String]
    public let respond: @Sendable (Bool) -> Void
}

public protocol NearbyReceiverDelegate: AnyObject, Sendable {
    func receiverDidUpdateState(isListening: Bool, error: String?)
    func receiverDidReceiveRequest(_ request: IncomingTransferRequest)
    func receiverDidUpdateProgress(transferID: UUID, progress: Double)
    func receiverDidFinishTransfer(transferID: UUID, savedURLs: [URL], receivedTexts: [String], error: String?)
}

/// Advertises this Mac on the local network as a Quick Share / Nearby Share receiver
/// and handles inbound transfers from Android Quick Share (e.g. Galaxy Z Fold 5).
public final class NearbyReceiver: @unchecked Sendable {
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "com.quicksharemac.receiver", qos: .userInitiated)
    private let deviceName: String
    public private(set) var endpointID: String
    private let transferLock = NSLock()
    private var activeTransport: NearbyConnectionTransport?
    private var userCancelled = false
    public weak var delegate: NearbyReceiverDelegate?

    public func cancelCurrentTransfer() {
        let transport = transferLock.withLock {
            userCancelled = true
            return activeTransport
        }
        transport?.close()
    }

    public init(deviceName: String = Host.current().localizedName ?? "MacBook Air") {
        self.deviceName = deviceName
        self.endpointID = NearbyServiceIdentifier.randomEndpointID()
    }

    public func start() {
        stop()
        endpointID = NearbyServiceIdentifier.randomEndpointID()
        do {
            let tcpOptions = NWProtocolTCP.Options()
            tcpOptions.noDelay = true
            let params = NWParameters(tls: nil, tcp: tcpOptions)
            params.includePeerToPeer = true
            params.serviceClass = .responsiveData
            let listener = try NWListener(using: params)

            let info = EndpointInfo(deviceType: .laptop, deviceName: deviceName)
            let txtData = NetService.data(fromTXTRecord: ["n": Data(info.base64URLEncoded().utf8)])
            let serviceName = NearbyServiceIdentifier.makeMDNSServiceName(endpointID: endpointID)
            listener.service = NWListener.Service(
                name: serviceName,
                type: NearbyServiceIdentifier.bonjourType,
                domain: "local.",
                txtRecord: txtData
            )

            listener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    self.delegate?.receiverDidUpdateState(isListening: true, error: nil)
                case .failed(let err):
                    self.delegate?.receiverDidUpdateState(isListening: false, error: err.localizedDescription)
                case .cancelled:
                    self.delegate?.receiverDidUpdateState(isListening: false, error: nil)
                default:
                    break
                }
            }

            listener.newConnectionHandler = { [weak self] conn in
                self?.handleInboundConnection(conn)
            }

            listener.start(queue: queue)
            self.listener = listener
        } catch {
            delegate?.receiverDidUpdateState(isListening: false, error: error.localizedDescription)
        }
    }

    public func stop() {
        listener?.cancel()
        listener = nil
        delegate?.receiverDidUpdateState(isListening: false, error: nil)
    }

    private func qsLog(_ msg: String) {
        let line = "[\(ISO8601DateFormatter().string(from: Date()))] \(msg)\n"
        let url = URL(fileURLWithPath: "/tmp/quicksharemac.log")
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

    private func handleInboundConnection(_ connection: NWConnection) {
        qsLog("New inbound connection from \(connection.endpoint)")
        Task { [weak self] in
            guard let self else { return }
            var transport = NearbyConnectionTransport(connection: connection)
            self.transferLock.withLock {
                self.userCancelled = false
                self.activeTransport = transport
            }
            let transferID = UUID()
            do {
                try await transport.start()
                qsLog("Transport ready")

                // 1. ConnectionRequest (plaintext OfflineFrame)
                let reqPacket = try await transport.receivePacket()
                qsLog("Received ConnectionRequest (\(reqPacket.count) bytes)")
                let reqFrame = try OfflineFrame(decoding: reqPacket)
                guard let connReq = reqFrame.v1?.connectionRequest else {
                    qsLog("Missing connectionRequest in OfflineFrame")
                    transport.close()
                    return
                }
                let peerEndpointID = connReq.endpointID
                let peerInfo = EndpointInfo.decode(from: connReq.endpointInfo)
                let senderName = peerInfo?.deviceName ?? (connReq.endpointName.isEmpty ? "Android Device" : connReq.endpointName)
                qsLog("Sender: \(senderName)")

                // 2. UKEY2 Server Handshake
                let ukey = UKEY2Session(role: .server)
                let clientInitRaw = try await transport.receivePacket()
                qsLog("Received Ukey2ClientInit (\(clientInitRaw.count) bytes)")
                let serverInitRaw = try ukey.handleClientInitAndMakeServerInit(clientInitRaw)
                try await transport.sendPacket(serverInitRaw)
                qsLog("Sent Ukey2ServerInit (\(serverInitRaw.count) bytes)")
                let clientFinishRaw = try await transport.receivePacket()
                qsLog("Received Ukey2ClientFinish (\(clientFinishRaw.count) bytes)")
                try ukey.handleClientFinish(clientFinishRaw)
                qsLog("UKEY2 established, PIN: \(ukey.pinCode)")

                // 3. Nearby Connections ConnectionResponse (plaintext: receive peer's first, then send ours)
                let peerRespData = try await transport.receivePacket()
                qsLog("Received peer ConnectionResponse (\(peerRespData.count) bytes)")
                let peerResp = try OfflineFrame(decoding: peerRespData)
                if peerResp.v1?.connectionResponse?.response == .reject {
                    qsLog("Peer rejected connection")
                    transport.close()
                    return
                }

                let connResp = OfflineFrame(v1: V1Frame(
                    type: .connectionResponse,
                    connectionResponse: ConnectionResponseFrame(status: 0, response: .accept)
                ))
                try await transport.sendPacket(connResp.encoded())
                qsLog("Sent ConnectionResponse(accept)")

                // 4. Immediately send our PairedKeyEncryption (6-byte secretIDHash, 72-byte signedData)
                let ourPKE = SharingFrame(v1: SharingV1Frame(
                    type: .pairedKeyEncryption,
                    pairedKeyEncryption: PairedKeyEncryptionFrame(
                        signedData: randomBytes(72),
                        secretIDHash: randomBytes(6)
                    )
                ))
                try await sendBytesPayload(ourPKE.encoded(), transport: transport, ukey: ukey)
                qsLog("Sent PairedKeyEncryption")

                // 5. Exchange Sharing frames over encrypted channel until IntroductionFrame arrives
                var intro: IntroductionFrame?
                var payloadBuffers: [Int64: (name: String, totalSize: Int64, fileHandle: FileHandle?, fileURL: URL?, isFile: Bool, receivedBytes: Int64, dataBuffer: Data)] = [:]

                while intro == nil {
                    let pkt = try await transport.receivePacket()
                    let frame = try ukey.decryptFrame(pkt)
                    qsLog("Decrypted OfflineFrame type: \(String(describing: frame.v1?.type))")
                    switch frame.v1?.type {
                    case .keepAlive:
                        let ack = OfflineFrame(v1: V1Frame(type: .keepAlive, keepAlive: KeepAliveFrame(ack: true)))
                        try await transport.sendPacket(try ukey.encryptFrame(ack))
                    case .payloadTransfer:
                        guard let pt = frame.v1?.payloadTransfer,
                              let header = pt.payloadHeader,
                              let chunk = pt.payloadChunk else { continue }
                        if header.type == .bytes {
                            var buf = payloadBuffers[header.id]?.dataBuffer ?? Data()
                            buf.append(chunk.body)
                            payloadBuffers[header.id] = (header.fileName, header.totalSize, nil, nil, false, Int64(buf.count), buf)

                            if (chunk.flags & 1) != 0 {
                                let sharingFrame = try SharingFrame(decoding: buf)
                                qsLog("Received SharingFrame type: \(String(describing: sharingFrame.v1?.type))")
                                switch sharingFrame.v1?.type {
                                case .pairedKeyEncryption:
                                    let pkr = SharingFrame(v1: SharingV1Frame(type: .pairedKeyResult, pairedKeyResult: PairedKeyResultFrame(status: .unable, osType: 4)))
                                    try await sendBytesPayload(pkr.encoded(), transport: transport, ukey: ukey)
                                    qsLog("Sent PairedKeyResult(unable)")
                                case .pairedKeyResult:
                                    break
                                case .introduction:
                                    intro = sharingFrame.v1?.introduction
                                    qsLog("Received IntroductionFrame: \(intro?.fileMetadata.count ?? 0) files, \(intro?.textMetadata.count ?? 0) texts")
                                case .cancel:
                                    qsLog("Peer canceled transfer")
                                    transport.close()
                                    return
                                default:
                                    break
                                }
                                payloadBuffers.removeValue(forKey: header.id)
                            }
                        }
                    case .disconnection:
                        qsLog("Peer sent Disconnection")
                        transport.close()
                        return
                    default:
                        break
                    }
                }

                guard let introduction = intro else {
                    transport.close()
                    return
                }

                // 5. Prompt user to Accept / Decline
                let fileSummaries = introduction.fileMetadata.map {
                    IncomingFileSummary(id: $0.id, name: $0.name, size: $0.size, payloadID: $0.payloadID, mimeType: $0.mimeType)
                }
                let textSummaries = introduction.textMetadata.map { $0.textTitle }

                let accepted = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
                    let request = IncomingTransferRequest(
                        senderName: senderName,
                        pinCode: ukey.pinCode,
                        files: fileSummaries,
                        textItems: textSummaries,
                        respond: { accept in
                            cont.resume(returning: accept)
                        }
                    )
                    self.delegate?.receiverDidReceiveRequest(request)
                }
                qsLog("User responded: \(accepted)")

                if !accepted {
                    let reject = SharingFrame(v1: SharingV1Frame(type: .response, connectionResponse: SharingConnectionResponseFrame(status: .reject)))
                    try await sendBytesPayload(reject.encoded(), transport: transport, ukey: ukey)
                    qsLog("Sent SharingConnectionResponse(reject)")
                    transport.close()
                    delegate?.receiverDidFinishTransfer(transferID: transferID, savedURLs: [], receivedTexts: [], error: nil)
                    return
                }

                let acceptFrame = SharingFrame(v1: SharingV1Frame(type: .response, connectionResponse: SharingConnectionResponseFrame(status: .accept)))
                try await sendBytesPayload(acceptFrame.encoded(), transport: transport, ukey: ukey)
                qsLog("Sent SharingConnectionResponse(accept)")

                // Request WIFI_HOTSPOT bandwidth upgrade for large transfers (> 5 MB) to bypass slow Wi-Fi routers
                let totalExpected = introduction.fileMetadata.reduce(Int64(0)) { $0 + $1.size }
                    + introduction.textMetadata.reduce(Int64(0)) { $0 + $1.size }
                if totalExpected > 5 * 1024 * 1024 {
                    let upgradeReq = OfflineFrame(v1: V1Frame(
                        type: .bandwidthUpgradeNegotiation,
                        bandwidthUpgradeNegotiation: BandwidthUpgradeNegotiationFrame(
                            eventType: .upgradePathRequest,
                            upgradePathInfo: .init(medium: 3, upgradePathRequest: .init(mediums: [3]))
                        )
                    ))
                    try? await transport.sendPacket(try ukey.encryptFrame(upgradeReq))
                    qsLog("Requested WIFI_HOTSPOT bandwidth upgrade for \(totalExpected) bytes")
                }

                // 6. Receive File & Text Payloads
                var totalReceived: Int64 = 0
                var savedURLs: [URL] = []
                var receivedTexts: [String] = []
                let expectedPayloads = Set(introduction.fileMetadata.map(\.payloadID) + introduction.textMetadata.map(\.payloadID))
                var completedPayloads = Set<Int64>()

                let downloadsDir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first!
                var lastProgressUpdate = Date.distantPast

                while completedPayloads.count < expectedPayloads.count {
                    let pkt = try await transport.receivePacket()
                    let frame = try ukey.decryptFrame(pkt)

                    if frame.v1?.type == .keepAlive {
                        let ack = OfflineFrame(v1: V1Frame(type: .keepAlive, keepAlive: KeepAliveFrame(ack: true)))
                        try await transport.sendPacket(try ukey.encryptFrame(ack))
                        continue
                    }
                    if frame.v1?.type == .bandwidthUpgradeNegotiation,
                       let bun = frame.v1?.bandwidthUpgradeNegotiation,
                       bun.eventType == .upgradePathAvailable,
                       let info = bun.upgradePathInfo,
                       info.medium == 3,
                       let creds = info.wifiHotspotCredentials {
                        qsLog("Received WIFI_HOTSPOT upgrade path: SSID=\(creds.ssid)")
                        do {
                            let newTransport = try await WifiHotspotUpgrader.connect(
                                credentials: creds,
                                localEndpointID: peerEndpointID.isEmpty ? endpointID : endpointID,
                                supportsAck: info.supportsClientIntroductionAck
                            )
                            let lastWrite = OfflineFrame(v1: V1Frame(
                                type: .bandwidthUpgradeNegotiation,
                                bandwidthUpgradeNegotiation: .init(eventType: .lastWriteToPriorChannel)
                            ))
                            try await transport.sendPacket(try ukey.encryptFrame(lastWrite))
                            let safeClose = OfflineFrame(v1: V1Frame(
                                type: .bandwidthUpgradeNegotiation,
                                bandwidthUpgradeNegotiation: .init(eventType: .safeToClosePriorChannel)
                            ))
                            try await newTransport.sendPacket(try ukey.encryptFrame(safeClose))
                            transport.close()
                            transport = newTransport
                            qsLog("Upgraded transfer to direct WIFI_HOTSPOT!")
                        } catch {
                            qsLog("WIFI_HOTSPOT upgrade failed (\(error.localizedDescription)); continuing on Wi-Fi LAN")
                            let failFrame = OfflineFrame(v1: V1Frame(
                                type: .bandwidthUpgradeNegotiation,
                                bandwidthUpgradeNegotiation: .init(eventType: .upgradeFailure, upgradePathInfo: .init(medium: 3))
                            ))
                            try? await transport.sendPacket(try ukey.encryptFrame(failFrame))
                        }
                        continue
                    }
                    if frame.v1?.type == .disconnection {
                        qsLog("Peer sent Disconnection during payload transfer")
                        break
                    }
                    guard frame.v1?.type == .payloadTransfer,
                          let pt = frame.v1?.payloadTransfer,
                          let header = pt.payloadHeader,
                          let chunk = pt.payloadChunk else { continue }

                    if header.type == .file {
                        if payloadBuffers[header.id] == nil {
                            let fileName = introduction.fileMetadata.first(where: { $0.payloadID == header.id })?.name ?? (header.fileName.isEmpty ? "QuickShare_\(header.id)" : header.fileName)
                            let destURL = uniqueDestinationURL(in: downloadsDir, fileName: fileName)
                            FileManager.default.createFile(atPath: destURL.path, contents: nil)
                            let fh = try FileHandle(forWritingTo: destURL)
                            payloadBuffers[header.id] = (fileName, header.totalSize, fh, destURL, true, 0, Data())
                            qsLog("Receiving file: \(destURL.lastPathComponent) (\(header.totalSize) bytes)")
                        }
                        if var entry = payloadBuffers[header.id] {
                            if !chunk.body.isEmpty {
                                try entry.fileHandle?.write(contentsOf: chunk.body)
                                entry.receivedBytes += Int64(chunk.body.count)
                                totalReceived += Int64(chunk.body.count)
                                payloadBuffers[header.id] = entry
                            }

                            if totalExpected > 0 {
                                let now = Date()
                                if now.timeIntervalSince(lastProgressUpdate) >= 0.08 || totalReceived >= totalExpected {
                                    lastProgressUpdate = now
                                    delegate?.receiverDidUpdateProgress(transferID: transferID, progress: min(1.0, Double(totalReceived) / Double(totalExpected)))
                                }
                            }

                            if (chunk.flags & 1) != 0 {
                                try entry.fileHandle?.close()
                                if let url = entry.fileURL {
                                    savedURLs.append(url)
                                    qsLog("Completed file: \(url.path) (\(entry.receivedBytes) bytes)")
                                }
                                completedPayloads.insert(header.id)
                                payloadBuffers.removeValue(forKey: header.id)
                            }
                        }
                    } else if header.type == .bytes {
                        var entry = payloadBuffers[header.id] ?? ("", header.totalSize, nil, nil, false, 0, Data())
                        entry.dataBuffer.append(chunk.body)
                        payloadBuffers[header.id] = entry
                        if (chunk.flags & 1) != 0 {
                            if expectedPayloads.contains(header.id) {
                                totalReceived += Int64(entry.dataBuffer.count)
                                if let text = String(data: entry.dataBuffer, encoding: .utf8) {
                                    receivedTexts.append(text)
                                    qsLog("Completed text payload (\(text.count) chars)")
                                }
                                completedPayloads.insert(header.id)
                            } else if let sharing = try? SharingFrame(decoding: entry.dataBuffer) {
                                qsLog("Post-accept SharingFrame: \(String(describing: sharing.v1?.type))")
                                if sharing.v1?.type == .cancel {
                                    qsLog("Peer canceled transfer")
                                    break
                                }
                            } else {
                                qsLog("Ignored unknown bytes payload \(header.id) (\(entry.dataBuffer.count) bytes)")
                            }
                            payloadBuffers.removeValue(forKey: header.id)
                        }
                    }
                }

                let disconnect = OfflineFrame(v1: V1Frame(type: .disconnection, disconnection: DisconnectionFrame(requestSafeToDisconnect: true, ackSafeToDisconnect: true)))
                try? await transport.sendPacket(try ukey.encryptFrame(disconnect))
                transport.close()
                self.transferLock.withLock {
                    self.activeTransport = nil
                }
                delegate?.receiverDidFinishTransfer(transferID: transferID, savedURLs: savedURLs, receivedTexts: receivedTexts, error: nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                    self?.start()
                }
            } catch {
                qsLog("ERROR in inbound connection: \(error)")
                transport.close()
                let cancelled = self.transferLock.withLock {
                    let c = self.userCancelled
                    self.activeTransport = nil
                    return c
                }
                delegate?.receiverDidFinishTransfer(transferID: transferID, savedURLs: [], receivedTexts: [], error: cancelled ? "Transfer cancelled" : error.localizedDescription)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                    self?.start()
                }
            }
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

    private func randomBytes(_ count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        _ = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        return Data(bytes)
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
