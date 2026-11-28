import XCTest
@testable import QuickShareCore

final class QuickShareCoreTests: XCTestCase {
    func testEndpointInfoRoundTrip() {
        let info = EndpointInfo(isVisible: true, deviceType: .laptop, deviceName: "MacBook Air M5")
        let encoded = info.base64URLEncoded()
        let decoded = EndpointInfo.decode(fromBase64URL: encoded)
        XCTAssertNotNil(decoded)
        XCTAssertEqual(decoded?.deviceType, .laptop)
        XCTAssertEqual(decoded?.isVisible, true)
        XCTAssertEqual(decoded?.deviceName, "MacBook Air M5")
        XCTAssertEqual(decoded?.advertisingToken, info.advertisingToken)
    }

    func testMDNSServiceNameRoundTrip() {
        let epID = "Z5F9"
        let serviceName = NearbyServiceIdentifier.makeMDNSServiceName(endpointID: epID)
        let parsed = NearbyServiceIdentifier.parseEndpointID(fromMDNSServiceName: serviceName)
        XCTAssertEqual(parsed, epID)
    }

    func testProtobufOfflineFrameAndSharingFrameRoundTrip() throws {
        let intro = SharingFrame(v1: SharingV1Frame(
            type: .introduction,
            introduction: IntroductionFrame(
                fileMetadata: [
                    FileMetadata(name: "photo.jpg", type: .image, payloadID: 42, size: 102400, mimeType: "image/jpeg", id: 99)
                ],
                startTransfer: true,
                useCase: 1
            )
        ))
        let decodedIntro = try SharingFrame(decoding: intro.encoded())
        XCTAssertEqual(decodedIntro.v1?.type, .introduction)
        XCTAssertEqual(decodedIntro.v1?.introduction?.fileMetadata.first?.name, "photo.jpg")
        XCTAssertEqual(decodedIntro.v1?.introduction?.fileMetadata.first?.payloadID, 42)
        XCTAssertEqual(decodedIntro.v1?.introduction?.fileMetadata.first?.size, 102400)

        let offline = OfflineFrame(v1: V1Frame(
            type: .payloadTransfer,
            payloadTransfer: PayloadTransferFrame(
                packetType: .data,
                payloadHeader: .init(id: 42, type: .file, totalSize: 102400, fileName: "photo.jpg"),
                payloadChunk: .init(flags: 1, offset: 0, body: Data("hello".utf8))
            )
        ))
        let decodedOffline = try OfflineFrame(decoding: offline.encoded())
        XCTAssertEqual(decodedOffline.v1?.type, .payloadTransfer)
        XCTAssertEqual(decodedOffline.v1?.payloadTransfer?.payloadHeader?.fileName, "photo.jpg")
        XCTAssertEqual(decodedOffline.v1?.payloadTransfer?.payloadChunk?.body, Data("hello".utf8))
    }

    func testUKEY2HandshakeAndEncryptedRoundTrip() throws {
        let client = UKEY2Session(role: .client)
        let server = UKEY2Session(role: .server)

        let clientInit = client.makeClientInit()
        let serverInit = try server.handleClientInitAndMakeServerInit(clientInit)
        let clientFinish = try client.handleServerInitAndMakeClientFinish(serverInit)
        try server.handleClientFinish(clientFinish)

        XCTAssertTrue(client.isEstablished)
        XCTAssertTrue(server.isEstablished)
        XCTAssertEqual(client.authKey, server.authKey)
        XCTAssertEqual(client.pinCode, server.pinCode)
        XCTAssertEqual(client.pinCode.count, 4)

        // Client -> Server encrypted frame
        let req = OfflineFrame(v1: V1Frame(type: .keepAlive, keepAlive: KeepAliveFrame(ack: false)))
        let encryptedFromClient = try client.encryptFrame(req)
        let decryptedAtServer = try server.decryptFrame(encryptedFromClient)
        XCTAssertEqual(decryptedAtServer.v1?.type, .keepAlive)
        XCTAssertEqual(decryptedAtServer.v1?.keepAlive?.ack, false)

        // Server -> Client encrypted frame
        let ack = OfflineFrame(v1: V1Frame(type: .keepAlive, keepAlive: KeepAliveFrame(ack: true)))
        let encryptedFromServer = try server.encryptFrame(ack)
        let decryptedAtClient = try client.decryptFrame(encryptedFromServer)
        XCTAssertEqual(decryptedAtClient.v1?.type, .keepAlive)
        XCTAssertEqual(decryptedAtClient.v1?.keepAlive?.ack, true)
    }

    func testBandwidthUpgradeNegotiationRoundTrip() throws {
        let addr = ServiceAddress(ipAddress: Data([192, 168, 49, 1]), port: 44556)
        let creds = BandwidthUpgradeNegotiationFrame.WifiHotspotCredentials(
            ssid: "DIRECT-XY-Android",
            password: "secretpassword123",
            port: 44556,
            gateway: "192.168.49.1",
            frequency: 5180,
            addressCandidates: [addr]
        )
        let frame = OfflineFrame(v1: V1Frame(
            type: .bandwidthUpgradeNegotiation,
            bandwidthUpgradeNegotiation: BandwidthUpgradeNegotiationFrame(
                eventType: .upgradePathAvailable,
                upgradePathInfo: .init(
                    medium: 3,
                    wifiHotspotCredentials: creds,
                    supportsClientIntroductionAck: true
                )
            )
        ))
        let decoded = try OfflineFrame(decoding: frame.encoded())
        let bun = decoded.v1?.bandwidthUpgradeNegotiation
        XCTAssertEqual(bun?.eventType, .upgradePathAvailable)
        XCTAssertEqual(bun?.upgradePathInfo?.medium, 3)
        XCTAssertEqual(bun?.upgradePathInfo?.wifiHotspotCredentials?.ssid, "DIRECT-XY-Android")
        XCTAssertEqual(bun?.upgradePathInfo?.wifiHotspotCredentials?.password, "secretpassword123")
        XCTAssertEqual(bun?.upgradePathInfo?.wifiHotspotCredentials?.addressCandidates.first?.ipv4String, "192.168.49.1")
        XCTAssertEqual(bun?.upgradePathInfo?.supportsClientIntroductionAck, true)
    }
}
