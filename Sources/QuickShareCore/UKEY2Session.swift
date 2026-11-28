import Foundation
import CryptoKit
import CommonCrypto

public enum UKEY2Error: Error, LocalizedError {
    case invalidState
    case invalidPublicKey
    case commitmentMismatch
    case unsupportedCipher
    case hmacVerificationFailed
    case cryptoFailure(Int32)
    case sequenceMismatch

    public var errorDescription: String? {
        switch self {
        case .invalidState: return "Invalid UKEY2 handshake state"
        case .invalidPublicKey: return "Invalid P-256 public key from peer"
        case .commitmentMismatch: return "UKEY2 commitment verification failed"
        case .unsupportedCipher: return "Peer does not support P256_SHA512"
        case .hmacVerificationFailed: return "SecureMessage HMAC verification failed"
        case .cryptoFailure(let code): return "CommonCrypto error: \(code)"
        case .sequenceMismatch: return "D2D sequence number mismatch"
        }
    }
}

/// Implements Google's UKEY2 (P-256 + SHA-512) key exchange and D2DConnectionContextV1
/// (AES-256-CBC + HMAC-SHA256) used by Nearby Connections / Quick Share.
public final class UKEY2Session {
    public enum Role {
        case client
        case server
    }

    public let role: Role
    private let privateKey = P256.KeyAgreement.PrivateKey()
    private var clientInitData: Data?
    private var serverInitData: Data?
    private var clientCommitment: Data?
    private var peerPublicKey: P256.KeyAgreement.PublicKey?

    private var encryptKey: [UInt8] = []
    private var decryptKey: [UInt8] = []
    private var sendHmacKey: SymmetricKey?
    private var recvHmacKey: SymmetricKey?

    private var sendSequence: Int32 = 0
    private var recvSequence: Int32 = 0

    public private(set) var pinCode: String = "0000"
    public private(set) var authKey: Data = Data()
    public private(set) var isEstablished: Bool = false

    public init(role: Role) {
        self.role = role
    }

    // MARK: - Client (Initiator) Handshake

    public func makeClientInit() -> Data {
        let serverInitBytes = makeEncodedServerInitPlaceholder()
        // Wait: in UKEY2, the client commits to its *own* Ukey2ClientFinished message!
        let clientFinished = Ukey2ClientFinished(publicKey: encodedLocalPublicKey())
        let clientFinishedMsg = Ukey2Message(messageType: .clientFinish, messageData: clientFinished.encoded())
        let commitment = Data(SHA512.hash(data: clientFinishedMsg.encoded()))

        var random = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, 32, &random)

        let clientInit = Ukey2ClientInit(
            version: 1,
            random: Data(random),
            cipherCommitments: [.init(handshakeCipher: 100, commitment: commitment)],
            nextProtocol: "AES_256_CBC-HMAC_SHA256"
        )
        let msgData = Ukey2Message(messageType: .clientInit, messageData: clientInit.encoded()).encoded()
        self.clientInitData = msgData
        _ = serverInitBytes
        return msgData
    }

    public func handleServerInitAndMakeClientFinish(_ serverInitRaw: Data) throws -> Data {
        guard role == .client else { throw UKEY2Error.invalidState }
        let msg = try Ukey2Message(decoding: serverInitRaw)
        guard msg.messageType == .serverInit else { throw UKEY2Error.invalidState }
        let serverInit = try Ukey2ServerInit(decoding: msg.messageData)
        guard serverInit.handshakeCipher == 100 else { throw UKEY2Error.unsupportedCipher }

        self.serverInitData = serverInitRaw
        self.peerPublicKey = try decodeGenericPublicKey(serverInit.publicKey)

        let clientFinished = Ukey2ClientFinished(publicKey: encodedLocalPublicKey())
        let finishRaw = Ukey2Message(messageType: .clientFinish, messageData: clientFinished.encoded()).encoded()

        try deriveSessionKeys()
        return finishRaw
    }

    // MARK: - Server (Responder) Handshake

    public func handleClientInitAndMakeServerInit(_ clientInitRaw: Data) throws -> Data {
        guard role == .server else { throw UKEY2Error.invalidState }
        let msg = try Ukey2Message(decoding: clientInitRaw)
        guard msg.messageType == .clientInit else { throw UKEY2Error.invalidState }
        let clientInit = try Ukey2ClientInit(decoding: msg.messageData)
        guard let p256 = clientInit.cipherCommitments.first(where: { $0.handshakeCipher == 100 }) else {
            throw UKEY2Error.unsupportedCipher
        }

        self.clientInitData = clientInitRaw
        self.clientCommitment = p256.commitment

        var random = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, 32, &random)

        let serverInit = Ukey2ServerInit(
            version: 1,
            random: Data(random),
            handshakeCipher: 100,
            publicKey: encodedLocalPublicKey()
        )
        let serverInitRaw = Ukey2Message(messageType: .serverInit, messageData: serverInit.encoded()).encoded()
        self.serverInitData = serverInitRaw
        return serverInitRaw
    }

    public func handleClientFinish(_ clientFinishRaw: Data) throws {
        guard role == .server, let expectedCommitment = clientCommitment else {
            throw UKEY2Error.invalidState
        }
        let actualCommitment = Data(SHA512.hash(data: clientFinishRaw))
        guard actualCommitment == expectedCommitment else {
            throw UKEY2Error.commitmentMismatch
        }

        let msg = try Ukey2Message(decoding: clientFinishRaw)
        guard msg.messageType == .clientFinish else { throw UKEY2Error.invalidState }
        let clientFinished = try Ukey2ClientFinished(decoding: msg.messageData)
        self.peerPublicKey = try decodeGenericPublicKey(clientFinished.publicKey)

        try deriveSessionKeys()
    }

    // MARK: - D2D Encryption & Decryption

    public func encryptFrame(_ frame: OfflineFrame) throws -> Data {
        guard isEstablished, let hmacKey = sendHmacKey else {
            throw UKEY2Error.invalidState
        }
        sendSequence += 1
        let d2d = DeviceToDeviceMessage(message: frame.encoded(), sequenceNumber: sendSequence)
        let plaintext = d2d.encoded()

        var iv = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, 16, &iv)
        let ivData = Data(iv)

        let ciphertext = try aes256CBC(operation: CCOperation(kCCEncrypt), key: encryptKey, iv: iv, input: plaintext)
        let metadata = GcmMetadata(type: 13, version: 1).encoded()
        let header = SecureMessageHeader(signatureScheme: 1, encryptionScheme: 2, iv: ivData, publicMetadata: metadata)
        let headerAndBody = SecureMessageHeaderAndBody(header: header, body: ciphertext).encoded()
        let signature = Data(HMAC<SHA256>.authenticationCode(for: headerAndBody, using: hmacKey))
        return SecureMessage(headerAndBody: headerAndBody, signature: signature).encoded()
    }

    public func decryptFrame(_ data: Data) throws -> OfflineFrame {
        guard isEstablished, let hmacKey = recvHmacKey else {
            throw UKEY2Error.invalidState
        }
        let secureMsg = try SecureMessage(decoding: data)
        let expectedMac = Data(HMAC<SHA256>.authenticationCode(for: secureMsg.headerAndBody, using: hmacKey))
        guard expectedMac == secureMsg.signature else {
            throw UKEY2Error.hmacVerificationFailed
        }

        let headerAndBody = try SecureMessageHeaderAndBody(decoding: secureMsg.headerAndBody)
        let iv = [UInt8](headerAndBody.header.iv)
        let plaintext = try aes256CBC(operation: CCOperation(kCCDecrypt), key: decryptKey, iv: iv, input: headerAndBody.body)
        let d2d = try DeviceToDeviceMessage(decoding: plaintext)
        recvSequence += 1
        guard d2d.sequenceNumber == recvSequence else {
            throw UKEY2Error.sequenceMismatch
        }
        return try OfflineFrame(decoding: d2d.message)
    }

    // MARK: - Key Derivation & Helpers

    private func makeEncodedServerInitPlaceholder() -> Data { Data() }

    private func encodedLocalPublicKey() -> Data {
        let raw = privateKey.publicKey.rawRepresentation // 64 bytes: 32 x + 32 y
        let x = Data([0x00]) + raw.prefix(32)
        let y = Data([0x00]) + raw.suffix(32)
        return GenericPublicKey(type: 1, ecP256PublicKey: EcP256PublicKey(x: x, y: y)).encoded()
    }

    private func decodeGenericPublicKey(_ data: Data) throws -> P256.KeyAgreement.PublicKey {
        let generic = try GenericPublicKey(decoding: data)
        guard generic.type == 1, let ec = generic.ecP256PublicKey else {
            throw UKEY2Error.invalidPublicKey
        }
        let x = normalize32Bytes(ec.x)
        let y = normalize32Bytes(ec.y)
        guard x.count == 32, y.count == 32 else {
            throw UKEY2Error.invalidPublicKey
        }
        return try P256.KeyAgreement.PublicKey(rawRepresentation: x + y)
    }

    private func normalize32Bytes(_ data: Data) -> Data {
        if data.count == 32 { return data }
        if data.count > 32 {
            return data.suffix(32)
        }
        return Data(repeating: 0, count: 32 - data.count) + data
    }

    private func deriveSessionKeys() throws {
        guard let peerKey = peerPublicKey,
              let clientInitData,
              let serverInitData else {
            throw UKEY2Error.invalidState
        }

        let sharedSecret = try privateKey.sharedSecretFromKeyAgreement(with: peerKey)
        let sharedRaw = sharedSecret.withUnsafeBytes { Data($0) }
        let derivedSecretKey = Data(SHA256.hash(data: sharedRaw))

        let ukeyInfo = clientInitData + serverInitData
        let authString = hkdf(ikm: SymmetricKey(data: derivedSecretKey), salt: Data("UKEY2 v1 auth".utf8), info: ukeyInfo, byteCount: 32)
        let nextSecret = hkdf(ikm: SymmetricKey(data: derivedSecretKey), salt: Data("UKEY2 v1 next".utf8), info: ukeyInfo, byteCount: 32)

        self.authKey = authString.withUnsafeBytes { Data($0) }
        self.pinCode = Self.pinCodeFromAuthKey(self.authKey)

        let d2dSalt = Data([
            0x82, 0xAA, 0x55, 0xA0, 0xD3, 0x97, 0xF8, 0x83, 0x46, 0xCA, 0x1C,
            0xEE, 0x8D, 0x39, 0x09, 0xB9, 0x5F, 0x13, 0xFA, 0x7D, 0xEB, 0x1D,
            0x4A, 0xB3, 0x83, 0x76, 0xB8, 0x25, 0x6D, 0xA8, 0x55, 0x10
        ])

        let d2dClientKey = hkdf(ikm: nextSecret, salt: d2dSalt, info: Data("client".utf8), byteCount: 32)
        let d2dServerKey = hkdf(ikm: nextSecret, salt: d2dSalt, info: Data("server".utf8), byteCount: 32)

        let smsgSalt = Data(SHA256.hash(data: Data("SecureMessage".utf8)))

        let clientEnc = hkdf(ikm: d2dClientKey, salt: smsgSalt, info: Data("ENC:2".utf8), byteCount: 32).withUnsafeBytes { [UInt8]($0) }
        let clientSig = hkdf(ikm: d2dClientKey, salt: smsgSalt, info: Data("SIG:1".utf8), byteCount: 32)
        let serverEnc = hkdf(ikm: d2dServerKey, salt: smsgSalt, info: Data("ENC:2".utf8), byteCount: 32).withUnsafeBytes { [UInt8]($0) }
        let serverSig = hkdf(ikm: d2dServerKey, salt: smsgSalt, info: Data("SIG:1".utf8), byteCount: 32)

        switch role {
        case .server:
            decryptKey = clientEnc
            recvHmacKey = clientSig
            encryptKey = serverEnc
            sendHmacKey = serverSig
        case .client:
            decryptKey = serverEnc
            recvHmacKey = serverSig
            encryptKey = clientEnc
            sendHmacKey = clientSig
        }
        isEstablished = true
    }

    private func hkdf(ikm: SymmetricKey, salt: Data, info: Data, byteCount: Int) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: ikm, salt: salt, info: info, outputByteCount: byteCount)
    }

    private func aes256CBC(operation: CCOperation, key: [UInt8], iv: [UInt8], input: Data) throws -> Data {
        let outLength = input.count + kCCBlockSizeAES128
        var outBytes = [UInt8](repeating: 0, count: outLength)
        var numBytesMoved = 0

        let status = input.withUnsafeBytes { inPtr in
            CCCrypt(
                operation,
                CCAlgorithm(kCCAlgorithmAES),
                CCOptions(kCCOptionPKCS7Padding),
                key,
                key.count,
                iv,
                inPtr.baseAddress,
                input.count,
                &outBytes,
                outLength,
                &numBytesMoved
            )
        }
        guard status == kCCSuccess else {
            throw UKEY2Error.cryptoFailure(status)
        }
        return Data(outBytes.prefix(numBytesMoved))
    }

    public static func pinCodeFromAuthKey(_ authKey: Data) -> String {
        var hash: Int = 0
        var multiplier: Int = 1
        for byte in authKey {
            let signed = Int(Int8(bitPattern: byte))
            hash = (hash + signed * multiplier) % 9973
            multiplier = (multiplier * 31) % 9973
        }
        return String(format: "%04d", abs(hash))
    }
}
