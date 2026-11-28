import Foundation
import AppKit
import Network
import ServiceManagement
import WidgetKit
import QuickShareCore

@MainActor
public final class QuickShareManager: ObservableObject {
    @Published public var isListening: Bool = false
    @Published public var receiverError: String?
    @Published public var pendingRequest: IncomingTransferRequest?
    @Published public var receiveProgress: Double?
    @Published public var receiveSpeedMBps: Double?
    @Published public var lastReceivedFiles: [URL] = []
    @Published public var lastReceivedTexts: [String] = []

    @Published public var discoveredPeers: [DiscoveredPeer] = []
    @Published public var filesToSend: [URL] = []
    @Published public var sendStatus: String?
    @Published public var sendProgress: Double?
    @Published public var sendPinCode: String?
    @Published public var sendError: String?
    @Published public var isSendWindowPresented: Bool = false

    @Published public var hotspotSSID: String {
        didSet { UserDefaults.standard.set(hotspotSSID, forKey: "hotspotSSID") }
    }
    @Published public var hotspotPassword: String {
        didSet { UserDefaults.standard.set(hotspotPassword, forKey: "hotspotPassword") }
    }
    @Published public var regularWifiSSID: String {
        didSet { UserDefaults.standard.set(regularWifiSSID, forKey: "regularWifiSSID") }
    }
    @Published public var isHotspotModeActive: Bool = false
    @Published public var hotspotStatus: String?
    @Published public var launchAtLogin: Bool = false

    private let receiver: NearbyReceiver
    private let shareMacReceiver: ShareMacReceiver
    private let sender: NearbySender
    private let pathMonitor = NWPathMonitor(requiredInterfaceType: .wifi)
    private var lastPathStatus: NWPath.Status?
    private var receiveStartTime: Date?
    private var receiveTotalBytes: Int64 = 0
    private var sendStartTime: Date?
    private var sendTotalBytes: Int64 = 0

    public init() {
        self.hotspotSSID = UserDefaults.standard.string(forKey: "hotspotSSID") ?? ""
        self.hotspotPassword = UserDefaults.standard.string(forKey: "hotspotPassword") ?? ""
        self.regularWifiSSID = UserDefaults.standard.string(forKey: "regularWifiSSID") ?? ""

        let hostName = Host.current().localizedName ?? "MacBook Air"
        self.receiver = NearbyReceiver(deviceName: hostName)
        self.shareMacReceiver = ShareMacReceiver(deviceName: hostName)
        self.sender = NearbySender(deviceName: hostName)
        self.receiver.delegate = self
        self.shareMacReceiver.delegate = self
        self.sender.delegate = self
        let rx = self.receiver
        self.sender.excludedEndpointIDProvider = { rx.endpointID }

        self.receiver.start()
        self.shareMacReceiver.start()
        self.sender.startBrowsing()

        // Register Launch at Login on first launch and sync state
        if !UserDefaults.standard.bool(forKey: "didConfigureLaunchAtLogin") {
            UserDefaults.standard.set(true, forKey: "didConfigureLaunchAtLogin")
            try? SMAppService.mainApp.register()
        }
        self.launchAtLogin = (SMAppService.mainApp.status == .enabled)

        // Sync Control Center toggle state
        UserDefaults(suiteName: "com.quicksharemac.shared")?.set(true, forKey: "receiverEnabled")
        DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.quicksharemac.toggleReceiver"),
            object: nil,
            queue: .main
        ) { [weak self] notif in
            let enabled = (notif.userInfo?["enabled"] as? Bool) ?? true
            Task { @MainActor in
                self?.toggleListening(enabled)
            }
        }

        setupDropletBridge()
        broadcastPeersToDroplet()

        pathMonitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in
                guard let self else { return }
                let changed = (self.lastPathStatus != nil && self.lastPathStatus != path.status)
                self.lastPathStatus = path.status
                if changed && path.status == .satisfied {
                    self.receiver.start()
                    self.shareMacReceiver.start()
                    self.sender.startBrowsing()
                }
            }
        }
        pathMonitor.start(queue: DispatchQueue(label: "com.quicksharemac.pathmonitor"))
    }

    private func setupDropletBridge() {
        let center = DistributedNotificationCenter.default()
        center.addObserver(forName: NSNotification.Name("com.quicksharemac.bridge.requestSync"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.broadcastPeersToDroplet()
            }
        }
        center.addObserver(forName: NSNotification.Name("com.quicksharemac.bridge.sendFiles"), object: nil, queue: .main) { [weak self] notif in
            let peerID = notif.userInfo?["peerID"] as? String
            let paths = notif.userInfo?["paths"] as? [String] ?? []
            Task { @MainActor in
                guard let self,
                      let peerID,
                      let peer = self.discoveredPeers.first(where: { $0.id == peerID }) else { return }
                let urls = paths.map { URL(fileURLWithPath: $0) }
                self.sendStartTime = Date()
                self.sendTotalBytes = urls.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
                self.sender.sendFiles(urls, to: peer)
            }
        }
        center.addObserver(forName: NSNotification.Name("com.quicksharemac.bridge.cancel"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.cancelActiveTransfer()
            }
        }
        center.addObserver(forName: NSNotification.Name("com.quicksharemac.bridge.respondIncoming"), object: nil, queue: .main) { [weak self] notif in
            let accept = (notif.userInfo?["accept"] as? Bool) ?? false
            Task { @MainActor in
                if accept {
                    self?.acceptPendingRequest()
                } else {
                    self?.declinePendingRequest()
                }
            }
        }
    }

    private func broadcastPeersToDroplet() {
        let list = discoveredPeers.map { ["id": $0.id, "name": $0.name] }
        DistributedNotificationCenter.default().postNotificationName(
            NSNotification.Name("com.quicksharemac.bridge.peers"),
            object: nil,
            userInfo: ["peers": list],
            deliverImmediately: true
        )
    }

    public func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
        } catch {
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
        }
    }

    public func toggleListening(_ enabled: Bool) {
        if enabled {
            receiver.start()
        } else {
            receiver.stop()
        }
        UserDefaults(suiteName: "com.quicksharemac.shared")?.set(enabled, forKey: "receiverEnabled")
        if #available(macOS 26.0, *) {
            ControlCenter.shared.reloadAllControls()
        }
    }

    public func refreshPeers() {
        sender.startBrowsing()
    }

    public func queueFilesToSend(_ urls: [URL]) {
        let valid = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !valid.isEmpty else { return }
        filesToSend = valid
        sendError = nil
        sendStatus = nil
        sendProgress = nil
        isSendWindowPresented = true
        NSApp.activate(ignoringOtherApps: true)
    }

    public func sendQueuedFiles(to peer: DiscoveredPeer) {
        guard !filesToSend.isEmpty else { return }
        sendError = nil
        sendProgress = nil
        sendStartTime = Date()
        sendTotalBytes = filesToSend.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        sender.sendFiles(filesToSend, to: peer)
    }

    public func cancelActiveTransfer() {
        sender.cancelCurrentTransfer()
        receiver.cancelCurrentTransfer()
        receiveProgress = nil
        sendProgress = nil
        sendStatus = nil
    }

    public func acceptPendingRequest() {
        guard let req = pendingRequest else { return }
        receiveProgress = 0.0
        receiveStartTime = Date()
        receiveTotalBytes = req.files.reduce(0) { $0 + $1.size }
        req.respond(true)
        pendingRequest = nil
    }

    public func declinePendingRequest() {
        guard let req = pendingRequest else { return }
        req.respond(false)
        pendingRequest = nil
        receiveProgress = nil
    }

    public func connectToHotspotMode() {
        hotspotStatus = "Connecting to \(hotspotSSID)…"
        Task {
            do {
                try await WifiSwitcher.connectToHotspot(ssid: hotspotSSID, password: hotspotPassword)
                self.isHotspotModeActive = true
                self.hotspotStatus = "On Hotspot (\(self.hotspotSSID)) — ready to share!"
                // Restart mDNS listener/browser on the new hotspot interface
                try? await Task.sleep(nanoseconds: 800_000_000)
                self.receiver.start()
                self.sender.startBrowsing()
            } catch {
                self.isHotspotModeActive = false
                self.hotspotStatus = error.localizedDescription
            }
        }
    }

    public func revertFromHotspotMode() {
        let currentHotspot = hotspotSSID
        let preferred = regularWifiSSID
        isHotspotModeActive = false
        hotspotStatus = "Reverting to regular Wi-Fi…"
        Task {
            await WifiSwitcher.revertToWifi(preferredSSID: preferred, excludingHotspotSSID: currentHotspot)
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            self.receiver.start()
            self.sender.startBrowsing()
            self.hotspotStatus = nil
        }
    }
}

extension QuickShareManager: NearbyReceiverDelegate {
    nonisolated public func receiverDidUpdateState(isListening: Bool, error: String?) {
        Task { @MainActor in
            self.isListening = isListening
            self.receiverError = error
        }
    }

    nonisolated public func receiverDidReceiveRequest(_ request: IncomingTransferRequest) {
        Task { @MainActor in
            self.pendingRequest = request
            DistributedNotificationCenter.default().postNotificationName(
                NSNotification.Name("com.quicksharemac.bridge.incoming"),
                object: nil,
                userInfo: [
                    "sender": request.senderName,
                    "pin": request.pinCode,
                    "files": request.files.map(\.name)
                ],
                deliverImmediately: true
            )
            let droppyRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: "com.iordv.Droppy").isEmpty
                || NSWorkspace.shared.runningApplications.contains(where: { $0.localizedName == "Droppy" })
            if !droppyRunning {
                self.presentIncomingAlert(request)
            }
        }
    }

    private func presentIncomingAlert(_ request: IncomingTransferRequest) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Quick Share from \(request.senderName)"
        let fileLines = request.files.map { "• \($0.name) (\(ByteCountFormatter.string(fromByteCount: $0.size, countStyle: .file)))" }
        let textLines = request.textItems.map { "• \($0)" }
        let itemsText = (fileLines + textLines).joined(separator: "\n")
        alert.informativeText = "PIN: \(request.pinCode)\n\n\(itemsText)"
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Accept")
        alert.addButton(withTitle: "Decline")
        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            self.acceptPendingRequest()
        } else {
            self.declinePendingRequest()
        }
    }

    private func postProgressToDroplet(progress: Double, label: String, totalBytes: Int64, startTime: Date?) {
        let clamped = max(0.0, min(1.0, progress))
        let bytesDone = Double(totalBytes) * clamped
        let elapsed = startTime.map { Date().timeIntervalSince($0) } ?? 0
        let bytesPerSecond = (elapsed > 0.15 && bytesDone > 0) ? (bytesDone / elapsed) : 0.0
        let etaSeconds: Double = (bytesPerSecond > 1024 && totalBytes > 0)
            ? max(0.0, (Double(totalBytes) - bytesDone) / bytesPerSecond)
            : -1.0

        DistributedNotificationCenter.default().postNotificationName(
            NSNotification.Name("com.quicksharemac.bridge.progress"),
            object: nil,
            userInfo: [
                "progress": clamped,
                "label": label,
                "bytesPerSecond": bytesPerSecond,
                "etaSeconds": etaSeconds,
                "totalBytes": totalBytes
            ],
            deliverImmediately: true
        )
    }

    nonisolated public func receiverDidUpdateProgress(transferID: UUID, progress: Double) {
        Task { @MainActor in
            self.receiveProgress = progress
            self.postProgressToDroplet(
                progress: progress,
                label: "Receiving…",
                totalBytes: self.receiveTotalBytes,
                startTime: self.receiveStartTime
            )
        }
    }

    nonisolated public func receiverDidFinishTransfer(transferID: UUID, savedURLs: [URL], receivedTexts: [String], error: String?) {
        Task { @MainActor in
            self.receiveProgress = nil
            self.receiveStartTime = nil
            if let error {
                DistributedNotificationCenter.default().postNotificationName(
                    NSNotification.Name("com.quicksharemac.bridge.done"),
                    object: nil,
                    userInfo: ["success": false, "message": error],
                    deliverImmediately: true
                )
            } else if !savedURLs.isEmpty {
                self.lastReceivedFiles = savedURLs
                DistributedNotificationCenter.default().postNotificationName(
                    NSNotification.Name("com.quicksharemac.bridge.done"),
                    object: nil,
                    userInfo: ["success": true, "message": "Saved \(savedURLs.first!.lastPathComponent)"],
                    deliverImmediately: true
                )
            } else if !receivedTexts.isEmpty {
                DistributedNotificationCenter.default().postNotificationName(
                    NSNotification.Name("com.quicksharemac.bridge.done"),
                    object: nil,
                    userInfo: ["success": true, "message": "Copied text to clipboard"],
                    deliverImmediately: true
                )
            }
            if !receivedTexts.isEmpty {
                self.lastReceivedTexts = receivedTexts
                if let first = receivedTexts.first {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(first, forType: .string)
                }
            }
            if let error {
                self.receiverError = error
            }
            if self.isHotspotModeActive {
                self.revertFromHotspotMode()
            }
        }
    }
}

extension QuickShareManager: NearbySenderDelegate {
    nonisolated public func senderDidUpdatePeers(_ peers: [DiscoveredPeer]) {
        Task { @MainActor in
            self.discoveredPeers = peers
            self.broadcastPeersToDroplet()
        }
    }

    nonisolated public func senderDidUpdateStatus(_ status: String, progress: Double?, pinCode: String?) {
        Task { @MainActor in
            self.sendStatus = status
            self.sendProgress = progress
            self.sendPinCode = pinCode
            if let progress {
                if self.sendStartTime == nil {
                    self.sendStartTime = Date()
                }
                self.postProgressToDroplet(
                    progress: progress,
                    label: status,
                    totalBytes: self.sendTotalBytes,
                    startTime: self.sendStartTime
                )
            }
        }
    }

    nonisolated public func senderDidFinish(error: String?) {
        Task { @MainActor in
            self.sendStartTime = nil
            if let error {
                self.sendError = error
                self.sendStatus = nil
                self.sendProgress = nil
                DistributedNotificationCenter.default().postNotificationName(
                    NSNotification.Name("com.quicksharemac.bridge.done"),
                    object: nil,
                    userInfo: ["success": false, "message": error],
                    deliverImmediately: true
                )
            } else {
                self.sendStatus = "Sent successfully!"
                self.sendProgress = 1.0
                DistributedNotificationCenter.default().postNotificationName(
                    NSNotification.Name("com.quicksharemac.bridge.done"),
                    object: nil,
                    userInfo: ["success": true, "message": "Sent to Android"],
                    deliverImmediately: true
                )
            }
            if self.isHotspotModeActive {
                self.revertFromHotspotMode()
            }
        }
    }
}

extension QuickShareManager: ShareMacReceiverDelegate {
    nonisolated public func shareMacDidReceiveRequest(sender: String, files: [ShareMacControlPayload.FileEntry], viaHotspot: Bool, respond: @escaping @Sendable (Bool) -> Void) {
        Task { @MainActor in
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "ShareMac from \(sender)"
            let modeLabel = viaHotspot ? "5 GHz Direct Hotspot (Zero Compression)" : "Wi-Fi LAN (Zero Compression)"
            let fileLines = files.map { "• \($0.name) (\(ByteCountFormatter.string(fromByteCount: $0.size, countStyle: .file)))" }.joined(separator: "\n")
            alert.informativeText = "\(modeLabel)\n\n\(fileLines)"
            alert.alertStyle = .informational
            alert.addButton(withTitle: "Accept")
            alert.addButton(withTitle: "Decline")
            let accepted = (alert.runModal() == .alertFirstButtonReturn)
            if accepted { self.receiveProgress = 0.0 }
            respond(accepted)
        }
    }

    nonisolated public func shareMacDidUpdateProgress(progress: Double, speedMBps: Double) {
        Task { @MainActor in
            self.receiveProgress = progress
            self.receiveSpeedMBps = speedMBps
        }
    }

    nonisolated public func shareMacDidFinish(savedURLs: [URL], error: String?) {
        Task { @MainActor in
            self.receiveProgress = nil
            self.receiveSpeedMBps = nil
            if !savedURLs.isEmpty {
                self.lastReceivedFiles = savedURLs
            }
            if let error {
                self.receiverError = error
            }
            if self.isHotspotModeActive {
                self.revertFromHotspotMode()
            }
        }
    }
}
