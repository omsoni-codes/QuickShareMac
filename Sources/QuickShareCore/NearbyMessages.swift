import Foundation

// MARK: - Nearby Connections OfflineWireFormats

public struct OfflineFrame: ProtobufEncodable, ProtobufDecodable, Sendable {
    public enum Version: Int32, Sendable {
        case unknown = 0
        case v1 = 1
    }

    public var version: Version = .v1
    public var v1: V1Frame?

    public init(version: Version = .v1, v1: V1Frame? = nil) {
        self.version = version
        self.v1 = v1
    }

    public func encode(into writer: inout ProtobufWriter) {
        writer.writeInt32(field: 1, value: version.rawValue)
        if let v1 { writer.writeMessage(field: 2, value: v1) }
    }

    public init(decoding data: Data) throws {
        var reader = ProtobufReader(data)
        while let (field, wireType) = try reader.readTag() {
            switch field {
            case 1: version = Version(rawValue: try reader.readInt32()) ?? .unknown
            case 2: v1 = try V1Frame(decoding: try reader.readBytes())
            default: try reader.skip(wireType: wireType)
            }
        }
    }
}

public struct V1Frame: ProtobufEncodable, ProtobufDecodable, Sendable {
    public enum FrameType: Int32, Sendable {
        case unknown = 0
        case connectionRequest = 1
        case connectionResponse = 2
        case payloadTransfer = 3
        case bandwidthUpgradeNegotiation = 4
        case keepAlive = 5
        case disconnection = 6
        case pairedKeyEncryption = 7
        case authenticationMessage = 8
        case authenticationResult = 9
    }

    public var type: FrameType = .unknown
    public var connectionRequest: ConnectionRequestFrame?
    public var connectionResponse: ConnectionResponseFrame?
    public var payloadTransfer: PayloadTransferFrame?
    public var bandwidthUpgradeNegotiation: BandwidthUpgradeNegotiationFrame?
    public var keepAlive: KeepAliveFrame?
    public var disconnection: DisconnectionFrame?

    public init(
        type: FrameType = .unknown,
        connectionRequest: ConnectionRequestFrame? = nil,
        connectionResponse: ConnectionResponseFrame? = nil,
        payloadTransfer: PayloadTransferFrame? = nil,
        bandwidthUpgradeNegotiation: BandwidthUpgradeNegotiationFrame? = nil,
        keepAlive: KeepAliveFrame? = nil,
        disconnection: DisconnectionFrame? = nil
    ) {
        self.type = type
        self.connectionRequest = connectionRequest
        self.connectionResponse = connectionResponse
        self.payloadTransfer = payloadTransfer
        self.bandwidthUpgradeNegotiation = bandwidthUpgradeNegotiation
        self.keepAlive = keepAlive
        self.disconnection = disconnection
    }

    public func encode(into writer: inout ProtobufWriter) {
        writer.writeInt32(field: 1, value: type.rawValue)
        if let connectionRequest { writer.writeMessage(field: 2, value: connectionRequest) }
        if let connectionResponse { writer.writeMessage(field: 3, value: connectionResponse) }
        if let payloadTransfer { writer.writeMessage(field: 4, value: payloadTransfer) }
        if let bandwidthUpgradeNegotiation { writer.writeMessage(field: 5, value: bandwidthUpgradeNegotiation) }
        if let keepAlive { writer.writeMessage(field: 6, value: keepAlive) }
        if let disconnection { writer.writeMessage(field: 7, value: disconnection) }
    }

    public init(decoding data: Data) throws {
        var reader = ProtobufReader(data)
        while let (field, wireType) = try reader.readTag() {
            switch field {
            case 1: type = FrameType(rawValue: try reader.readInt32()) ?? .unknown
            case 2: connectionRequest = try ConnectionRequestFrame(decoding: try reader.readBytes())
            case 3: connectionResponse = try ConnectionResponseFrame(decoding: try reader.readBytes())
            case 4: payloadTransfer = try PayloadTransferFrame(decoding: try reader.readBytes())
            case 5: bandwidthUpgradeNegotiation = try BandwidthUpgradeNegotiationFrame(decoding: try reader.readBytes())
            case 6: keepAlive = try KeepAliveFrame(decoding: try reader.readBytes())
            case 7: disconnection = try DisconnectionFrame(decoding: try reader.readBytes())
            default: try reader.skip(wireType: wireType)
            }
        }
    }
}

public struct ConnectionRequestFrame: ProtobufEncodable, ProtobufDecodable, Sendable {
    public var endpointID: String = ""
    public var endpointName: String = ""
    public var handshakeData: Data = Data()
    public var nonce: Int32 = 0
    public var mediums: [Int32] = [5] // 5 = WIFI_LAN
    public var endpointInfo: Data = Data()
    public var keepAliveIntervalMillis: Int32 = 5000
    public var keepAliveTimeoutMillis: Int32 = 30000

    public init(
        endpointID: String = "",
        endpointName: String = "",
        handshakeData: Data = Data(),
        nonce: Int32 = Int32.random(in: 1...Int32.max),
        mediums: [Int32] = [5],
        endpointInfo: Data = Data(),
        keepAliveIntervalMillis: Int32 = 5000,
        keepAliveTimeoutMillis: Int32 = 30000
    ) {
        self.endpointID = endpointID
        self.endpointName = endpointName
        self.handshakeData = handshakeData
        self.nonce = nonce
        self.mediums = mediums
        self.endpointInfo = endpointInfo
        self.keepAliveIntervalMillis = keepAliveIntervalMillis
        self.keepAliveTimeoutMillis = keepAliveTimeoutMillis
    }

    public func encode(into writer: inout ProtobufWriter) {
        writer.writeString(field: 1, value: endpointID)
        if !endpointName.isEmpty { writer.writeString(field: 2, value: endpointName) }
        if !handshakeData.isEmpty { writer.writeBytes(field: 3, value: handshakeData) }
        writer.writeInt32(field: 4, value: nonce)
        for m in mediums { writer.writeInt32(field: 5, value: m) }
        if !endpointInfo.isEmpty { writer.writeBytes(field: 6, value: endpointInfo) }
        writer.writeInt32(field: 8, value: keepAliveIntervalMillis)
        writer.writeInt32(field: 9, value: keepAliveTimeoutMillis)
    }

    public init(decoding data: Data) throws {
        mediums = []
        var reader = ProtobufReader(data)
        while let (field, wireType) = try reader.readTag() {
            switch field {
            case 1: endpointID = try reader.readString()
            case 2: endpointName = try reader.readString()
            case 3: handshakeData = try reader.readBytes()
            case 4: nonce = try reader.readInt32()
            case 5: mediums.append(try reader.readInt32())
            case 6: endpointInfo = try reader.readBytes()
            case 8: keepAliveIntervalMillis = try reader.readInt32()
            case 9: keepAliveTimeoutMillis = try reader.readInt32()
            default: try reader.skip(wireType: wireType)
            }
        }
    }
}

public struct ConnectionResponseFrame: ProtobufEncodable, ProtobufDecodable, Sendable {
    public enum ResponseStatus: Int32, Sendable {
        case unknown = 0
        case accept = 1
        case reject = 2
    }

    public var status: Int32 = 0 // 0 = STATUS_OK
    public var handshakeData: Data = Data()
    public var response: ResponseStatus = .accept

    public init(status: Int32 = 0, handshakeData: Data = Data(), response: ResponseStatus = .accept) {
        self.status = status
        self.handshakeData = handshakeData
        self.response = response
    }

    public func encode(into writer: inout ProtobufWriter) {
        writer.writeInt32(field: 1, value: status)
        if !handshakeData.isEmpty { writer.writeBytes(field: 2, value: handshakeData) }
        writer.writeInt32(field: 3, value: response.rawValue)
    }

    public init(decoding data: Data) throws {
        var reader = ProtobufReader(data)
        while let (field, wireType) = try reader.readTag() {
            switch field {
            case 1: status = try reader.readInt32()
            case 2: handshakeData = try reader.readBytes()
            case 3: response = ResponseStatus(rawValue: try reader.readInt32()) ?? .unknown
            default: try reader.skip(wireType: wireType)
            }
        }
    }
}

public struct PayloadTransferFrame: ProtobufEncodable, ProtobufDecodable, Sendable {
    public enum PacketType: Int32, Sendable {
        case unknown = 0
        case data = 1
        case control = 2
        case payloadAck = 3
    }

    public struct PayloadHeader: ProtobufEncodable, ProtobufDecodable, Sendable {
        public enum PayloadType: Int32, Sendable {
            case unknown = 0
            case bytes = 1
            case file = 2
            case stream = 3
        }

        public var id: Int64 = 0
        public var type: PayloadType = .bytes
        public var totalSize: Int64 = 0
        public var fileName: String = ""
        public var parentFolder: String = ""

        public init(id: Int64 = 0, type: PayloadType = .bytes, totalSize: Int64 = 0, fileName: String = "", parentFolder: String = "") {
            self.id = id
            self.type = type
            self.totalSize = totalSize
            self.fileName = fileName
            self.parentFolder = parentFolder
        }

        public func encode(into writer: inout ProtobufWriter) {
            writer.writeInt64(field: 1, value: id)
            writer.writeInt32(field: 2, value: type.rawValue)
            writer.writeInt64(field: 3, value: totalSize)
            if !fileName.isEmpty { writer.writeString(field: 5, value: fileName) }
            if !parentFolder.isEmpty { writer.writeString(field: 6, value: parentFolder) }
        }

        public init(decoding data: Data) throws {
            var reader = ProtobufReader(data)
            while let (field, wireType) = try reader.readTag() {
                switch field {
                case 1: id = try reader.readInt64()
                case 2: type = PayloadType(rawValue: try reader.readInt32()) ?? .unknown
                case 3: totalSize = try reader.readInt64()
                case 5: fileName = try reader.readString()
                case 6: parentFolder = try reader.readString()
                default: try reader.skip(wireType: wireType)
                }
            }
        }
    }

    public struct PayloadChunk: ProtobufEncodable, ProtobufDecodable, Sendable {
        public var flags: Int32 = 0 // 1 = LAST_CHUNK
        public var offset: Int64 = 0
        public var body: Data = Data()

        public init(flags: Int32 = 0, offset: Int64 = 0, body: Data = Data()) {
            self.flags = flags
            self.offset = offset
            self.body = body
        }

        public func encode(into writer: inout ProtobufWriter) {
            writer.writeInt32(field: 1, value: flags)
            writer.writeInt64(field: 2, value: offset)
            writer.writeBytes(field: 3, value: body)
        }

        public init(decoding data: Data) throws {
            var reader = ProtobufReader(data)
            while let (field, wireType) = try reader.readTag() {
                switch field {
                case 1: flags = try reader.readInt32()
                case 2: offset = try reader.readInt64()
                case 3: body = try reader.readBytes()
                default: try reader.skip(wireType: wireType)
                }
            }
        }
    }

    public struct ControlMessage: ProtobufEncodable, ProtobufDecodable, Sendable {
        public enum EventType: Int32, Sendable {
            case unknown = 0
            case payloadError = 1
            case payloadCanceled = 2
        }
        public var event: EventType = .unknown
        public var offset: Int64 = 0

        public init(event: EventType = .unknown, offset: Int64 = 0) {
            self.event = event
            self.offset = offset
        }

        public func encode(into writer: inout ProtobufWriter) {
            writer.writeInt32(field: 1, value: event.rawValue)
            writer.writeInt64(field: 2, value: offset)
        }

        public init(decoding data: Data) throws {
            var reader = ProtobufReader(data)
            while let (field, wireType) = try reader.readTag() {
                switch field {
                case 1: event = EventType(rawValue: try reader.readInt32()) ?? .unknown
                case 2: offset = try reader.readInt64()
                default: try reader.skip(wireType: wireType)
                }
            }
        }
    }

    public var packetType: PacketType = .unknown
    public var payloadHeader: PayloadHeader?
    public var payloadChunk: PayloadChunk?
    public var controlMessage: ControlMessage?

    public init(packetType: PacketType = .unknown, payloadHeader: PayloadHeader? = nil, payloadChunk: PayloadChunk? = nil, controlMessage: ControlMessage? = nil) {
        self.packetType = packetType
        self.payloadHeader = payloadHeader
        self.payloadChunk = payloadChunk
        self.controlMessage = controlMessage
    }

    public func encode(into writer: inout ProtobufWriter) {
        writer.writeInt32(field: 1, value: packetType.rawValue)
        if let payloadHeader { writer.writeMessage(field: 2, value: payloadHeader) }
        if let payloadChunk { writer.writeMessage(field: 3, value: payloadChunk) }
        if let controlMessage { writer.writeMessage(field: 4, value: controlMessage) }
    }

    public init(decoding data: Data) throws {
        var reader = ProtobufReader(data)
        while let (field, wireType) = try reader.readTag() {
            switch field {
            case 1: packetType = PacketType(rawValue: try reader.readInt32()) ?? .unknown
            case 2: payloadHeader = try PayloadHeader(decoding: try reader.readBytes())
            case 3: payloadChunk = try PayloadChunk(decoding: try reader.readBytes())
            case 4: controlMessage = try ControlMessage(decoding: try reader.readBytes())
            default: try reader.skip(wireType: wireType)
            }
        }
    }
}

public struct KeepAliveFrame: ProtobufEncodable, ProtobufDecodable, Sendable {
    public var ack: Bool = false

    public init(ack: Bool = false) { self.ack = ack }

    public func encode(into writer: inout ProtobufWriter) {
        writer.writeBool(field: 1, value: ack)
    }

    public init(decoding data: Data) throws {
        var reader = ProtobufReader(data)
        while let (field, wireType) = try reader.readTag() {
            switch field {
            case 1: ack = try reader.readBool()
            default: try reader.skip(wireType: wireType)
            }
        }
    }
}

public struct DisconnectionFrame: ProtobufEncodable, ProtobufDecodable, Sendable {
    public var requestSafeToDisconnect: Bool = false
    public var ackSafeToDisconnect: Bool = false

    public init(requestSafeToDisconnect: Bool = false, ackSafeToDisconnect: Bool = false) {
        self.requestSafeToDisconnect = requestSafeToDisconnect
        self.ackSafeToDisconnect = ackSafeToDisconnect
    }

    public func encode(into writer: inout ProtobufWriter) {
        writer.writeBool(field: 1, value: requestSafeToDisconnect)
        writer.writeBool(field: 2, value: ackSafeToDisconnect)
    }

    public init(decoding data: Data) throws {
        var reader = ProtobufReader(data)
        while let (field, wireType) = try reader.readTag() {
            switch field {
            case 1: requestSafeToDisconnect = try reader.readBool()
            case 2: ackSafeToDisconnect = try reader.readBool()
            default: try reader.skip(wireType: wireType)
            }
        }
    }
}

public struct ServiceAddress: ProtobufEncodable, ProtobufDecodable, Sendable {
    public var ipAddress: Data = Data()
    public var port: Int32 = 0

    public init(ipAddress: Data = Data(), port: Int32 = 0) {
        self.ipAddress = ipAddress
        self.port = port
    }

    public var ipv4String: String? {
        guard ipAddress.count == 4 else { return nil }
        return ipAddress.map { String($0) }.joined(separator: ".")
    }

    public func encode(into writer: inout ProtobufWriter) {
        if !ipAddress.isEmpty { writer.writeBytes(field: 1, value: ipAddress) }
        if port != 0 { writer.writeInt32(field: 2, value: port) }
    }

    public init(decoding data: Data) throws {
        var reader = ProtobufReader(data)
        while let (field, wireType) = try reader.readTag() {
            switch field {
            case 1: ipAddress = try reader.readBytes()
            case 2: port = try reader.readInt32()
            default: try reader.skip(wireType: wireType)
            }
        }
    }
}

public struct BandwidthUpgradeNegotiationFrame: ProtobufEncodable, ProtobufDecodable, Sendable {
    public enum EventType: Int32, Sendable {
        case unknown = 0
        case upgradePathAvailable = 1
        case lastWriteToPriorChannel = 2
        case safeToClosePriorChannel = 3
        case clientIntroduction = 4
        case upgradeFailure = 5
        case clientIntroductionAck = 6
        case upgradePathRequest = 7
    }

    public struct WifiHotspotCredentials: ProtobufEncodable, ProtobufDecodable, Sendable {
        public var ssid: String = ""
        public var password: String = ""
        public var port: Int32 = 0
        public var gateway: String = "0.0.0.0"
        public var frequency: Int32 = -1
        public var addressCandidates: [ServiceAddress] = []

        public init(ssid: String = "", password: String = "", port: Int32 = 0, gateway: String = "0.0.0.0", frequency: Int32 = -1, addressCandidates: [ServiceAddress] = []) {
            self.ssid = ssid
            self.password = password
            self.port = port
            self.gateway = gateway
            self.frequency = frequency
            self.addressCandidates = addressCandidates
        }

        public func encode(into writer: inout ProtobufWriter) {
            if !ssid.isEmpty { writer.writeString(field: 1, value: ssid) }
            if !password.isEmpty { writer.writeString(field: 2, value: password) }
            if port != 0 { writer.writeInt32(field: 3, value: port) }
            if !gateway.isEmpty { writer.writeString(field: 4, value: gateway) }
            if frequency != -1 { writer.writeInt32(field: 5, value: frequency) }
            for addr in addressCandidates { writer.writeMessage(field: 6, value: addr) }
        }

        public init(decoding data: Data) throws {
            var reader = ProtobufReader(data)
            while let (field, wireType) = try reader.readTag() {
                switch field {
                case 1: ssid = try reader.readString()
                case 2: password = try reader.readString()
                case 3: port = try reader.readInt32()
                case 4: gateway = try reader.readString()
                case 5: frequency = try reader.readInt32()
                case 6: addressCandidates.append(try ServiceAddress(decoding: try reader.readBytes()))
                default: try reader.skip(wireType: wireType)
                }
            }
        }
    }

    public struct UpgradePathRequest: ProtobufEncodable, ProtobufDecodable, Sendable {
        public var mediums: [Int32] = []

        public init(mediums: [Int32] = []) { self.mediums = mediums }

        public func encode(into writer: inout ProtobufWriter) {
            for m in mediums { writer.writeInt32(field: 1, value: m) }
        }

        public init(decoding data: Data) throws {
            var reader = ProtobufReader(data)
            while let (field, wireType) = try reader.readTag() {
                switch field {
                case 1:
                    if wireType == .lengthDelimited {
                        let packed = try reader.readBytes()
                        var pr = ProtobufReader(packed)
                        while !pr.isAtEnd { mediums.append(try pr.readInt32()) }
                    } else {
                        mediums.append(try reader.readInt32())
                    }
                default: try reader.skip(wireType: wireType)
                }
            }
        }
    }

    public struct UpgradePathInfo: ProtobufEncodable, ProtobufDecodable, Sendable {
        public var medium: Int32 = 0 // 3 = WIFI_HOTSPOT, 5 = WIFI_LAN
        public var wifiHotspotCredentials: WifiHotspotCredentials?
        public var supportsDisablingEncryption: Bool = false
        public var supportsClientIntroductionAck: Bool = false
        public var upgradePathRequest: UpgradePathRequest?

        public init(
            medium: Int32 = 0,
            wifiHotspotCredentials: WifiHotspotCredentials? = nil,
            supportsDisablingEncryption: Bool = false,
            supportsClientIntroductionAck: Bool = false,
            upgradePathRequest: UpgradePathRequest? = nil
        ) {
            self.medium = medium
            self.wifiHotspotCredentials = wifiHotspotCredentials
            self.supportsDisablingEncryption = supportsDisablingEncryption
            self.supportsClientIntroductionAck = supportsClientIntroductionAck
            self.upgradePathRequest = upgradePathRequest
        }

        public func encode(into writer: inout ProtobufWriter) {
            writer.writeInt32(field: 1, value: medium)
            if let wifiHotspotCredentials { writer.writeMessage(field: 2, value: wifiHotspotCredentials) }
            if supportsDisablingEncryption { writer.writeBool(field: 7, value: true) }
            if supportsClientIntroductionAck { writer.writeBool(field: 9, value: true) }
            if let upgradePathRequest { writer.writeMessage(field: 10, value: upgradePathRequest) }
        }

        public init(decoding data: Data) throws {
            var reader = ProtobufReader(data)
            while let (field, wireType) = try reader.readTag() {
                switch field {
                case 1: medium = try reader.readInt32()
                case 2: wifiHotspotCredentials = try WifiHotspotCredentials(decoding: try reader.readBytes())
                case 7: supportsDisablingEncryption = try reader.readBool()
                case 9: supportsClientIntroductionAck = try reader.readBool()
                case 10: upgradePathRequest = try UpgradePathRequest(decoding: try reader.readBytes())
                default: try reader.skip(wireType: wireType)
                }
            }
        }
    }

    public struct ClientIntroduction: ProtobufEncodable, ProtobufDecodable, Sendable {
        public var endpointID: String = ""
        public var supportsDisablingEncryption: Bool = false

        public init(endpointID: String = "", supportsDisablingEncryption: Bool = false) {
            self.endpointID = endpointID
            self.supportsDisablingEncryption = supportsDisablingEncryption
        }

        public func encode(into writer: inout ProtobufWriter) {
            writer.writeString(field: 1, value: endpointID)
            if supportsDisablingEncryption { writer.writeBool(field: 2, value: true) }
        }

        public init(decoding data: Data) throws {
            var reader = ProtobufReader(data)
            while let (field, wireType) = try reader.readTag() {
                switch field {
                case 1: endpointID = try reader.readString()
                case 2: supportsDisablingEncryption = try reader.readBool()
                default: try reader.skip(wireType: wireType)
                }
            }
        }
    }

    public var eventType: EventType = .unknown
    public var upgradePathInfo: UpgradePathInfo?
    public var clientIntroduction: ClientIntroduction?

    public init(eventType: EventType = .unknown, upgradePathInfo: UpgradePathInfo? = nil, clientIntroduction: ClientIntroduction? = nil) {
        self.eventType = eventType
        self.upgradePathInfo = upgradePathInfo
        self.clientIntroduction = clientIntroduction
    }

    public func encode(into writer: inout ProtobufWriter) {
        writer.writeInt32(field: 1, value: eventType.rawValue)
        if let upgradePathInfo { writer.writeMessage(field: 2, value: upgradePathInfo) }
        if let clientIntroduction { writer.writeMessage(field: 3, value: clientIntroduction) }
    }

    public init(decoding data: Data) throws {
        var reader = ProtobufReader(data)
        while let (field, wireType) = try reader.readTag() {
            switch field {
            case 1: eventType = EventType(rawValue: try reader.readInt32()) ?? .unknown
            case 2: upgradePathInfo = try UpgradePathInfo(decoding: try reader.readBytes())
            case 3: clientIntroduction = try ClientIntroduction(decoding: try reader.readBytes())
            default: try reader.skip(wireType: wireType)
            }
        }
    }
}

// MARK: - UKEY2 & SecureMessage

public struct Ukey2Message: ProtobufEncodable, ProtobufDecodable, Sendable {
    public enum MessageType: Int32, Sendable {
        case unknown = 0
        case alert = 1
        case clientInit = 2
        case serverInit = 3
        case clientFinish = 4
    }

    public var messageType: MessageType = .unknown
    public var messageData: Data = Data()

    public init(messageType: MessageType = .unknown, messageData: Data = Data()) {
        self.messageType = messageType
        self.messageData = messageData
    }

    public func encode(into writer: inout ProtobufWriter) {
        writer.writeInt32(field: 1, value: messageType.rawValue)
        writer.writeBytes(field: 2, value: messageData)
    }

    public init(decoding data: Data) throws {
        var reader = ProtobufReader(data)
        while let (field, wireType) = try reader.readTag() {
            switch field {
            case 1: messageType = MessageType(rawValue: try reader.readInt32()) ?? .unknown
            case 2: messageData = try reader.readBytes()
            default: try reader.skip(wireType: wireType)
            }
        }
    }
}

public struct Ukey2ClientInit: ProtobufEncodable, ProtobufDecodable, Sendable {
    public struct CipherCommitment: ProtobufEncodable, ProtobufDecodable, Sendable {
        public var handshakeCipher: Int32 = 100 // P256_SHA512
        public var commitment: Data = Data()

        public init(handshakeCipher: Int32 = 100, commitment: Data = Data()) {
            self.handshakeCipher = handshakeCipher
            self.commitment = commitment
        }

        public func encode(into writer: inout ProtobufWriter) {
            writer.writeInt32(field: 1, value: handshakeCipher)
            writer.writeBytes(field: 2, value: commitment)
        }

        public init(decoding data: Data) throws {
            var reader = ProtobufReader(data)
            while let (field, wireType) = try reader.readTag() {
                switch field {
                case 1: handshakeCipher = try reader.readInt32()
                case 2: commitment = try reader.readBytes()
                default: try reader.skip(wireType: wireType)
                }
            }
        }
    }

    public var version: Int32 = 1
    public var random: Data = Data()
    public var cipherCommitments: [CipherCommitment] = []
    public var nextProtocol: String = "AES_256_CBC-HMAC_SHA256"

    public init(version: Int32 = 1, random: Data = Data(), cipherCommitments: [CipherCommitment] = [], nextProtocol: String = "AES_256_CBC-HMAC_SHA256") {
        self.version = version
        self.random = random
        self.cipherCommitments = cipherCommitments
        self.nextProtocol = nextProtocol
    }

    public func encode(into writer: inout ProtobufWriter) {
        writer.writeInt32(field: 1, value: version)
        writer.writeBytes(field: 2, value: random)
        for c in cipherCommitments { writer.writeMessage(field: 3, value: c) }
        writer.writeString(field: 4, value: nextProtocol)
    }

    public init(decoding data: Data) throws {
        var reader = ProtobufReader(data)
        while let (field, wireType) = try reader.readTag() {
            switch field {
            case 1: version = try reader.readInt32()
            case 2: random = try reader.readBytes()
            case 3: cipherCommitments.append(try CipherCommitment(decoding: try reader.readBytes()))
            case 4: nextProtocol = try reader.readString()
            default: try reader.skip(wireType: wireType)
            }
        }
    }
}

public struct Ukey2ServerInit: ProtobufEncodable, ProtobufDecodable, Sendable {
    public var version: Int32 = 1
    public var random: Data = Data()
    public var handshakeCipher: Int32 = 100
    public var publicKey: Data = Data()

    public init(version: Int32 = 1, random: Data = Data(), handshakeCipher: Int32 = 100, publicKey: Data = Data()) {
        self.version = version
        self.random = random
        self.handshakeCipher = handshakeCipher
        self.publicKey = publicKey
    }

    public func encode(into writer: inout ProtobufWriter) {
        writer.writeInt32(field: 1, value: version)
        writer.writeBytes(field: 2, value: random)
        writer.writeInt32(field: 3, value: handshakeCipher)
        writer.writeBytes(field: 4, value: publicKey)
    }

    public init(decoding data: Data) throws {
        var reader = ProtobufReader(data)
        while let (field, wireType) = try reader.readTag() {
            switch field {
            case 1: version = try reader.readInt32()
            case 2: random = try reader.readBytes()
            case 3: handshakeCipher = try reader.readInt32()
            case 4: publicKey = try reader.readBytes()
            default: try reader.skip(wireType: wireType)
            }
        }
    }
}

public struct Ukey2ClientFinished: ProtobufEncodable, ProtobufDecodable, Sendable {
    public var publicKey: Data = Data()

    public init(publicKey: Data = Data()) { self.publicKey = publicKey }

    public func encode(into writer: inout ProtobufWriter) {
        writer.writeBytes(field: 1, value: publicKey)
    }

    public init(decoding data: Data) throws {
        var reader = ProtobufReader(data)
        while let (field, wireType) = try reader.readTag() {
            switch field {
            case 1: publicKey = try reader.readBytes()
            default: try reader.skip(wireType: wireType)
            }
        }
    }
}

public struct EcP256PublicKey: ProtobufEncodable, ProtobufDecodable, Sendable {
    public var x: Data = Data()
    public var y: Data = Data()

    public init(x: Data = Data(), y: Data = Data()) {
        self.x = x
        self.y = y
    }

    public func encode(into writer: inout ProtobufWriter) {
        writer.writeBytes(field: 1, value: x)
        writer.writeBytes(field: 2, value: y)
    }

    public init(decoding data: Data) throws {
        var reader = ProtobufReader(data)
        while let (field, wireType) = try reader.readTag() {
            switch field {
            case 1: x = try reader.readBytes()
            case 2: y = try reader.readBytes()
            default: try reader.skip(wireType: wireType)
            }
        }
    }
}

public struct GenericPublicKey: ProtobufEncodable, ProtobufDecodable, Sendable {
    public var type: Int32 = 1 // EC_P256 = 1
    public var ecP256PublicKey: EcP256PublicKey?

    public init(type: Int32 = 1, ecP256PublicKey: EcP256PublicKey? = nil) {
        self.type = type
        self.ecP256PublicKey = ecP256PublicKey
    }

    public func encode(into writer: inout ProtobufWriter) {
        writer.writeInt32(field: 1, value: type)
        if let ecP256PublicKey { writer.writeMessage(field: 2, value: ecP256PublicKey) }
    }

    public init(decoding data: Data) throws {
        var reader = ProtobufReader(data)
        while let (field, wireType) = try reader.readTag() {
            switch field {
            case 1: type = try reader.readInt32()
            case 2: ecP256PublicKey = try EcP256PublicKey(decoding: try reader.readBytes())
            default: try reader.skip(wireType: wireType)
            }
        }
    }
}

public struct SecureMessage: ProtobufEncodable, ProtobufDecodable, Sendable {
    public var headerAndBody: Data = Data()
    public var signature: Data = Data()

    public init(headerAndBody: Data = Data(), signature: Data = Data()) {
        self.headerAndBody = headerAndBody
        self.signature = signature
    }

    public func encode(into writer: inout ProtobufWriter) {
        writer.writeBytes(field: 1, value: headerAndBody)
        writer.writeBytes(field: 2, value: signature)
    }

    public init(decoding data: Data) throws {
        var reader = ProtobufReader(data)
        while let (field, wireType) = try reader.readTag() {
            switch field {
            case 1: headerAndBody = try reader.readBytes()
            case 2: signature = try reader.readBytes()
            default: try reader.skip(wireType: wireType)
            }
        }
    }
}

public struct GcmMetadata: ProtobufEncodable, ProtobufDecodable, Sendable {
    public var type: Int32 = 13 // DEVICE_TO_DEVICE_MESSAGE = 13
    public var version: Int32 = 1

    public init(type: Int32 = 13, version: Int32 = 1) {
        self.type = type
        self.version = version
    }

    public func encode(into writer: inout ProtobufWriter) {
        writer.writeInt32(field: 1, value: type)
        writer.writeInt32(field: 2, value: version)
    }

    public init(decoding data: Data) throws {
        var reader = ProtobufReader(data)
        while let (field, wireType) = try reader.readTag() {
            switch field {
            case 1: type = try reader.readInt32()
            case 2: version = try reader.readInt32()
            default: try reader.skip(wireType: wireType)
            }
        }
    }
}

public struct SecureMessageHeader: ProtobufEncodable, ProtobufDecodable, Sendable {
    public var signatureScheme: Int32 = 1 // HMAC_SHA256 = 1
    public var encryptionScheme: Int32 = 2 // AES_256_CBC = 2
    public var iv: Data = Data()
    public var publicMetadata: Data = Data()

    public init(signatureScheme: Int32 = 1, encryptionScheme: Int32 = 2, iv: Data = Data(), publicMetadata: Data = Data()) {
        self.signatureScheme = signatureScheme
        self.encryptionScheme = encryptionScheme
        self.iv = iv
        self.publicMetadata = publicMetadata
    }

    public func encode(into writer: inout ProtobufWriter) {
        writer.writeInt32(field: 1, value: signatureScheme)
        writer.writeInt32(field: 2, value: encryptionScheme)
        if !iv.isEmpty { writer.writeBytes(field: 5, value: iv) }
        if !publicMetadata.isEmpty { writer.writeBytes(field: 6, value: publicMetadata) }
    }

    public init(decoding data: Data) throws {
        var reader = ProtobufReader(data)
        while let (field, wireType) = try reader.readTag() {
            switch field {
            case 1: signatureScheme = try reader.readInt32()
            case 2: encryptionScheme = try reader.readInt32()
            case 5: iv = try reader.readBytes()
            case 6: publicMetadata = try reader.readBytes()
            default: try reader.skip(wireType: wireType)
            }
        }
    }
}

public struct SecureMessageHeaderAndBody: ProtobufEncodable, ProtobufDecodable, Sendable {
    public var header: SecureMessageHeader = SecureMessageHeader()
    public var body: Data = Data()

    public init(header: SecureMessageHeader = SecureMessageHeader(), body: Data = Data()) {
        self.header = header
        self.body = body
    }

    public func encode(into writer: inout ProtobufWriter) {
        writer.writeMessage(field: 1, value: header)
        writer.writeBytes(field: 2, value: body)
    }

    public init(decoding data: Data) throws {
        var reader = ProtobufReader(data)
        while let (field, wireType) = try reader.readTag() {
            switch field {
            case 1: header = try SecureMessageHeader(decoding: try reader.readBytes())
            case 2: body = try reader.readBytes()
            default: try reader.skip(wireType: wireType)
            }
        }
    }
}

public struct DeviceToDeviceMessage: ProtobufEncodable, ProtobufDecodable, Sendable {
    public var message: Data = Data()
    public var sequenceNumber: Int32 = 0

    public init(message: Data = Data(), sequenceNumber: Int32 = 0) {
        self.message = message
        self.sequenceNumber = sequenceNumber
    }

    public func encode(into writer: inout ProtobufWriter) {
        writer.writeBytes(field: 1, value: message)
        writer.writeInt32(field: 2, value: sequenceNumber)
    }

    public init(decoding data: Data) throws {
        var reader = ProtobufReader(data)
        while let (field, wireType) = try reader.readTag() {
            switch field {
            case 1: message = try reader.readBytes()
            case 2: sequenceNumber = try reader.readInt32()
            default: try reader.skip(wireType: wireType)
            }
        }
    }
}

// MARK: - Nearby Sharing WireFormat

public struct SharingFrame: ProtobufEncodable, ProtobufDecodable, Sendable {
    public var version: Int32 = 1
    public var v1: SharingV1Frame?

    public init(version: Int32 = 1, v1: SharingV1Frame? = nil) {
        self.version = version
        self.v1 = v1
    }

    public func encode(into writer: inout ProtobufWriter) {
        writer.writeInt32(field: 1, value: version)
        if let v1 { writer.writeMessage(field: 2, value: v1) }
    }

    public init(decoding data: Data) throws {
        var reader = ProtobufReader(data)
        while let (field, wireType) = try reader.readTag() {
            switch field {
            case 1: version = try reader.readInt32()
            case 2: v1 = try SharingV1Frame(decoding: try reader.readBytes())
            default: try reader.skip(wireType: wireType)
            }
        }
    }
}

public struct SharingV1Frame: ProtobufEncodable, ProtobufDecodable, Sendable {
    public enum FrameType: Int32, Sendable {
        case unknown = 0
        case introduction = 1
        case response = 2
        case pairedKeyEncryption = 3
        case pairedKeyResult = 4
        case certificateInfo = 5
        case cancel = 6
    }

    public var type: FrameType = .unknown
    public var introduction: IntroductionFrame?
    public var connectionResponse: SharingConnectionResponseFrame?
    public var pairedKeyEncryption: PairedKeyEncryptionFrame?
    public var pairedKeyResult: PairedKeyResultFrame?

    public init(
        type: FrameType = .unknown,
        introduction: IntroductionFrame? = nil,
        connectionResponse: SharingConnectionResponseFrame? = nil,
        pairedKeyEncryption: PairedKeyEncryptionFrame? = nil,
        pairedKeyResult: PairedKeyResultFrame? = nil
    ) {
        self.type = type
        self.introduction = introduction
        self.connectionResponse = connectionResponse
        self.pairedKeyEncryption = pairedKeyEncryption
        self.pairedKeyResult = pairedKeyResult
    }

    public func encode(into writer: inout ProtobufWriter) {
        writer.writeInt32(field: 1, value: type.rawValue)
        if let introduction { writer.writeMessage(field: 2, value: introduction) }
        if let connectionResponse { writer.writeMessage(field: 3, value: connectionResponse) }
        if let pairedKeyEncryption { writer.writeMessage(field: 4, value: pairedKeyEncryption) }
        if let pairedKeyResult { writer.writeMessage(field: 5, value: pairedKeyResult) }
    }

    public init(decoding data: Data) throws {
        var reader = ProtobufReader(data)
        while let (field, wireType) = try reader.readTag() {
            switch field {
            case 1: type = FrameType(rawValue: try reader.readInt32()) ?? .unknown
            case 2: introduction = try IntroductionFrame(decoding: try reader.readBytes())
            case 3: connectionResponse = try SharingConnectionResponseFrame(decoding: try reader.readBytes())
            case 4: pairedKeyEncryption = try PairedKeyEncryptionFrame(decoding: try reader.readBytes())
            case 5: pairedKeyResult = try PairedKeyResultFrame(decoding: try reader.readBytes())
            default: try reader.skip(wireType: wireType)
            }
        }
    }
}

public struct FileMetadata: ProtobufEncodable, ProtobufDecodable, Sendable {
    public enum FileType: Int32, Sendable {
        case unknown = 0
        case image = 1
        case video = 2
        case androidApp = 3
        case audio = 4
        case document = 5
        case contactCard = 6
    }

    public var name: String = ""
    public var type: FileType = .unknown
    public var payloadID: Int64 = 0
    public var size: Int64 = 0
    public var mimeType: String = "application/octet-stream"
    public var id: Int64 = 0
    public var parentFolder: String = ""

    public init(name: String = "", type: FileType = .unknown, payloadID: Int64 = 0, size: Int64 = 0, mimeType: String = "application/octet-stream", id: Int64 = 0, parentFolder: String = "") {
        self.name = name
        self.type = type
        self.payloadID = payloadID
        self.size = size
        self.mimeType = mimeType
        self.id = id
        self.parentFolder = parentFolder
    }

    public func encode(into writer: inout ProtobufWriter) {
        writer.writeString(field: 1, value: name)
        writer.writeInt32(field: 2, value: type.rawValue)
        writer.writeInt64(field: 3, value: payloadID)
        writer.writeInt64(field: 4, value: size)
        writer.writeString(field: 5, value: mimeType)
        writer.writeInt64(field: 6, value: id)
        if !parentFolder.isEmpty { writer.writeString(field: 7, value: parentFolder) }
    }

    public init(decoding data: Data) throws {
        var reader = ProtobufReader(data)
        while let (field, wireType) = try reader.readTag() {
            switch field {
            case 1: name = try reader.readString()
            case 2: type = FileType(rawValue: try reader.readInt32()) ?? .unknown
            case 3: payloadID = try reader.readInt64()
            case 4: size = try reader.readInt64()
            case 5: mimeType = try reader.readString()
            case 6: id = try reader.readInt64()
            case 7: parentFolder = try reader.readString()
            default: try reader.skip(wireType: wireType)
            }
        }
    }
}

public struct TextMetadata: ProtobufEncodable, ProtobufDecodable, Sendable {
    public enum TextType: Int32, Sendable {
        case unknown = 0
        case text = 1
        case url = 2
        case address = 3
        case phoneNumber = 4
    }

    public var textTitle: String = ""
    public var type: TextType = .text
    public var payloadID: Int64 = 0
    public var size: Int64 = 0
    public var id: Int64 = 0

    public init(textTitle: String = "", type: TextType = .text, payloadID: Int64 = 0, size: Int64 = 0, id: Int64 = 0) {
        self.textTitle = textTitle
        self.type = type
        self.payloadID = payloadID
        self.size = size
        self.id = id
    }

    public func encode(into writer: inout ProtobufWriter) {
        writer.writeString(field: 1, value: textTitle)
        writer.writeInt32(field: 2, value: type.rawValue)
        writer.writeInt64(field: 3, value: payloadID)
        writer.writeInt64(field: 4, value: size)
        writer.writeInt64(field: 5, value: id)
    }

    public init(decoding data: Data) throws {
        var reader = ProtobufReader(data)
        while let (field, wireType) = try reader.readTag() {
            switch field {
            case 1: textTitle = try reader.readString()
            case 2: type = TextType(rawValue: try reader.readInt32()) ?? .unknown
            case 3: payloadID = try reader.readInt64()
            case 4: size = try reader.readInt64()
            case 5: id = try reader.readInt64()
            default: try reader.skip(wireType: wireType)
            }
        }
    }
}

public struct IntroductionFrame: ProtobufEncodable, ProtobufDecodable, Sendable {
    public var fileMetadata: [FileMetadata] = []
    public var textMetadata: [TextMetadata] = []
    public var startTransfer: Bool = true
    public var useCase: Int32 = 1 // NEARBY_SHARE = 1

    public init(fileMetadata: [FileMetadata] = [], textMetadata: [TextMetadata] = [], startTransfer: Bool = true, useCase: Int32 = 1) {
        self.fileMetadata = fileMetadata
        self.textMetadata = textMetadata
        self.startTransfer = startTransfer
        self.useCase = useCase
    }

    public func encode(into writer: inout ProtobufWriter) {
        for f in fileMetadata { writer.writeMessage(field: 1, value: f) }
        for t in textMetadata { writer.writeMessage(field: 2, value: t) }
        writer.writeBool(field: 6, value: startTransfer)
        writer.writeInt32(field: 8, value: useCase)
    }

    public init(decoding data: Data) throws {
        var reader = ProtobufReader(data)
        while let (field, wireType) = try reader.readTag() {
            switch field {
            case 1: fileMetadata.append(try FileMetadata(decoding: try reader.readBytes()))
            case 2: textMetadata.append(try TextMetadata(decoding: try reader.readBytes()))
            case 6: startTransfer = try reader.readBool()
            case 8: useCase = try reader.readInt32()
            default: try reader.skip(wireType: wireType)
            }
        }
    }
}

public struct SharingConnectionResponseFrame: ProtobufEncodable, ProtobufDecodable, Sendable {
    public enum Status: Int32, Sendable {
        case unknown = 0
        case accept = 1
        case reject = 2
        case notEnoughSpace = 3
        case unsupportedAttachmentType = 4
        case timedOut = 5
    }

    public var status: Status = .accept

    public init(status: Status = .accept) { self.status = status }

    public func encode(into writer: inout ProtobufWriter) {
        writer.writeInt32(field: 1, value: status.rawValue)
    }

    public init(decoding data: Data) throws {
        var reader = ProtobufReader(data)
        while let (field, wireType) = try reader.readTag() {
            switch field {
            case 1: status = Status(rawValue: try reader.readInt32()) ?? .unknown
            default: try reader.skip(wireType: wireType)
            }
        }
    }
}

public struct PairedKeyEncryptionFrame: ProtobufEncodable, ProtobufDecodable, Sendable {
    public var signedData: Data = Data()
    public var secretIDHash: Data = Data()

    public init(signedData: Data = Data(), secretIDHash: Data = Data()) {
        self.signedData = signedData
        self.secretIDHash = secretIDHash
    }

    public func encode(into writer: inout ProtobufWriter) {
        if !signedData.isEmpty { writer.writeBytes(field: 1, value: signedData) }
        if !secretIDHash.isEmpty { writer.writeBytes(field: 2, value: secretIDHash) }
    }

    public init(decoding data: Data) throws {
        var reader = ProtobufReader(data)
        while let (field, wireType) = try reader.readTag() {
            switch field {
            case 1: signedData = try reader.readBytes()
            case 2: secretIDHash = try reader.readBytes()
            default: try reader.skip(wireType: wireType)
            }
        }
    }
}

public struct PairedKeyResultFrame: ProtobufEncodable, ProtobufDecodable, Sendable {
    public enum Status: Int32, Sendable {
        case unknown = 0
        case success = 1
        case fail = 2
        case unable = 3
    }

    public var status: Status = .unable
    public var osType: Int32 = 4 // APPLE / UNKNOWN = 0, ANDROID = 1, CHROME_OS = 2, WINDOWS = 3, APPLE = 4

    public init(status: Status = .unable, osType: Int32 = 4) {
        self.status = status
        self.osType = osType
    }

    public func encode(into writer: inout ProtobufWriter) {
        writer.writeInt32(field: 1, value: status.rawValue)
        writer.writeInt32(field: 2, value: osType)
    }

    public init(decoding data: Data) throws {
        var reader = ProtobufReader(data)
        while let (field, wireType) = try reader.readTag() {
            switch field {
            case 1: status = Status(rawValue: try reader.readInt32()) ?? .unknown
            case 2: osType = try reader.readInt32()
            default: try reader.skip(wireType: wireType)
            }
        }
    }
}
