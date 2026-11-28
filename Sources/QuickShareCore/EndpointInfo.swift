import Foundation
import CryptoKit

/// Encodes and decodes Nearby Share / Quick Share mDNS service names and TXT `n` records.
public enum NearbyDeviceType: UInt8, Sendable {
    case unknown = 0
    case phone = 1
    case tablet = 2
    case laptop = 3
    case watch = 4
    case tv = 5
}

public struct EndpointInfo: Sendable, Equatable {
    public let version: UInt8
    public let isVisible: Bool
    public let deviceType: NearbyDeviceType
    public let advertisingToken: Data // 16 bytes
    public let deviceName: String?

    public init(
        version: UInt8 = 0,
        isVisible: Bool = true,
        deviceType: NearbyDeviceType = .laptop,
        advertisingToken: Data? = nil,
        deviceName: String?
    ) {
        self.version = version & 0x07
        self.isVisible = isVisible
        self.deviceType = deviceType
        if let token = advertisingToken, token.count == 16 {
            self.advertisingToken = token
        } else {
            var bytes = [UInt8](repeating: 0, count: 16)
            _ = SecRandomCopyBytes(kSecRandomDefault, 16, &bytes)
            self.advertisingToken = Data(bytes)
        }
        self.deviceName = deviceName
    }

    /// Serializes EndpointInfo into raw bytes (used in `ConnectionRequestFrame.endpoint_info` and Base64URL TXT `n`).
    public func serialized() -> Data {
        var data = Data()
        var bitfield: UInt8 = (version & 0x07) << 5
        if !isVisible {
            bitfield |= (1 << 4)
        }
        bitfield |= ((deviceType.rawValue & 0x07) << 1)
        data.append(bitfield)
        data.append(advertisingToken)

        if let name = deviceName, !name.isEmpty {
            let nameBytes = Data(name.utf8.prefix(255))
            // Nearby Share EndpointInfo encodes the trailing display name as length-prefixed UTF-8.
            data.append(UInt8(nameBytes.count))
            data.append(nameBytes)
        }
        return data
    }

    public func base64URLEncoded() -> String {
        serialized().base64URLEncodedString()
    }

    public static func decode(fromBase64URL str: String) -> EndpointInfo? {
        guard let raw = Data(base64URLEncoded: str) else { return nil }
        return decode(from: raw)
    }

    public static func decode(from data: Data) -> EndpointInfo? {
        guard data.count >= 17 else { return nil }
        let bitfield = data[0]
        let version = (bitfield >> 5) & 0x07
        let isVisible = ((bitfield >> 4) & 0x01) == 0
        let deviceType = NearbyDeviceType(rawValue: (bitfield >> 1) & 0x07) ?? .unknown
        let token = data.subdata(in: 1..<17)

        var deviceName: String?
        if data.count > 17 {
            let nameLen = Int(data[17])
            if nameLen > 0, 18 + nameLen <= data.count {
                let nameData = data.subdata(in: 18..<(18 + nameLen))
                deviceName = String(data: nameData, encoding: .utf8)
            }
        }

        return EndpointInfo(
            version: version,
            isVisible: isVisible,
            deviceType: deviceType,
            advertisingToken: token,
            deviceName: deviceName
        )
    }
}

public enum NearbyServiceIdentifier {
    /// Fixed Bonjour/mDNS service type for Google Nearby Share / Quick Share over Wi-Fi LAN.
    public static let bonjourType = "_FC9F5ED42C8A._tcp"
    public static let serviceId = "NearbySharing"

    /// Generates a 4-character alphanumeric endpoint ID (matching Android Nearby Connections).
    public static func randomEndpointID() -> String {
        let chars = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz")
        return String((0..<4).map { _ in chars.randomElement()! })
    }

    /// Encodes the mDNS instance name: Base64URL( [PCP (0x23)] + endpointID(4 bytes) + [0xFC, 0x9F, 0x5E] + [0, 0] )
    public static func makeMDNSServiceName(endpointID: String) -> String {
        var raw = Data()
        raw.append(0x23) // PCP
        raw.append(contentsOf: endpointID.utf8.prefix(4))
        raw.append(contentsOf: [0xFC, 0x9F, 0x5E]) // NearbySharing Service ID hash
        raw.append(contentsOf: [0x00, 0x00])
        return raw.base64URLEncodedString()
    }

    /// Extracts the 4-byte endpointID from an mDNS instance name if valid.
    public static func parseEndpointID(fromMDNSServiceName name: String) -> String? {
        guard let data = Data(base64URLEncoded: name), data.count >= 5 else { return nil }
        return String(data: data.subdata(in: 1..<5), encoding: .utf8)
    }
}

extension Data {
    public func base64URLEncodedString() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public init?(base64URLEncoded string: String) {
        var base64 = string
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder > 0 {
            base64 += String(repeating: "=", count: 4 - remainder)
        }
        self.init(base64Encoded: base64)
    }
}
