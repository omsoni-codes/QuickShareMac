import Foundation

/// Minimal, zero-dependency binary Protobuf encoder/decoder supporting proto2/proto3 wire formats
/// used by Google Nearby Connections, UKEY2, SecureMessage, and Quick Share.
public enum ProtobufWireType: UInt64 {
    case varint = 0
    case fixed64 = 1
    case lengthDelimited = 2
    case fixed32 = 5
}

public enum ProtobufError: Error, LocalizedError {
    case truncated
    case invalidVarint
    case invalidWireType(UInt64)
    case invalidUTF8

    public var errorDescription: String? {
        switch self {
        case .truncated: return "Truncated protobuf data"
        case .invalidVarint: return "Invalid protobuf varint"
        case .invalidWireType(let t): return "Unsupported protobuf wire type: \(t)"
        case .invalidUTF8: return "Invalid UTF-8 string in protobuf"
        }
    }
}

public struct ProtobufWriter {
    public private(set) var data = Data()

    public init() {}

    public mutating func writeVarint(_ value: UInt64) {
        var v = value
        while true {
            if (v & ~0x7F) == 0 {
                data.append(UInt8(v))
                return
            }
            data.append(UInt8((v & 0x7F) | 0x80))
            v >>= 7
        }
    }

    public mutating func writeTag(field: Int, wireType: ProtobufWireType) {
        writeVarint(UInt64(field << 3) | wireType.rawValue)
    }

    public mutating func writeInt32(field: Int, value: Int32) {
        writeTag(field: field, wireType: .varint)
        writeVarint(UInt64(bitPattern: Int64(value)))
    }

    public mutating func writeUInt32(field: Int, value: UInt32) {
        writeTag(field: field, wireType: .varint)
        writeVarint(UInt64(value))
    }

    public mutating func writeInt64(field: Int, value: Int64) {
        writeTag(field: field, wireType: .varint)
        writeVarint(UInt64(bitPattern: value))
    }

    public mutating func writeBool(field: Int, value: Bool) {
        writeTag(field: field, wireType: .varint)
        writeVarint(value ? 1 : 0)
    }

    public mutating func writeBytes(field: Int, value: Data) {
        writeTag(field: field, wireType: .lengthDelimited)
        writeVarint(UInt64(value.count))
        data.append(value)
    }

    public mutating func writeString(field: Int, value: String) {
        writeBytes(field: field, value: Data(value.utf8))
    }

    public mutating func writeMessage<T: ProtobufEncodable>(field: Int, value: T) {
        writeBytes(field: field, value: value.encoded())
    }
}

public struct ProtobufReader {
    private let data: Data
    private var offset: Int = 0

    public init(_ data: Data) {
        self.data = data
    }

    public var isAtEnd: Bool { offset >= data.count }

    public mutating func readVarint() throws -> UInt64 {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        while offset < data.count {
            let byte = data[offset]
            offset += 1
            result |= UInt64(byte & 0x7F) << shift
            if (byte & 0x80) == 0 {
                return result
            }
            shift += 7
            if shift >= 64 {
                throw ProtobufError.invalidVarint
            }
        }
        throw ProtobufError.truncated
    }

    public mutating func readTag() throws -> (field: Int, wireType: ProtobufWireType)? {
        if isAtEnd { return nil }
        let tag = try readVarint()
        let field = Int(tag >> 3)
        let rawType = tag & 0x07
        guard let wireType = ProtobufWireType(rawValue: rawType) else {
            throw ProtobufError.invalidWireType(rawType)
        }
        return (field, wireType)
    }

    public mutating func readBytes() throws -> Data {
        let len = Int(try readVarint())
        guard len >= 0, offset + len <= data.count else {
            throw ProtobufError.truncated
        }
        let slice = data.subdata(in: offset..<(offset + len))
        offset += len
        return slice
    }

    public mutating func readString() throws -> String {
        let bytes = try readBytes()
        guard let s = String(data: bytes, encoding: .utf8) else {
            throw ProtobufError.invalidUTF8
        }
        return s
    }

    public mutating func readInt32() throws -> Int32 {
        Int32(truncatingIfNeeded: try readVarint())
    }

    public mutating func readUInt32() throws -> UInt32 {
        UInt32(truncatingIfNeeded: try readVarint())
    }

    public mutating func readInt64() throws -> Int64 {
        Int64(bitPattern: try readVarint())
    }

    public mutating func readBool() throws -> Bool {
        try readVarint() != 0
    }

    public mutating func skip(wireType: ProtobufWireType) throws {
        switch wireType {
        case .varint:
            _ = try readVarint()
        case .fixed64:
            guard offset + 8 <= data.count else { throw ProtobufError.truncated }
            offset += 8
        case .lengthDelimited:
            _ = try readBytes()
        case .fixed32:
            guard offset + 4 <= data.count else { throw ProtobufError.truncated }
            offset += 4
        }
    }
}

public protocol ProtobufEncodable {
    func encode(into writer: inout ProtobufWriter)
}

extension ProtobufEncodable {
    public func encoded() -> Data {
        var writer = ProtobufWriter()
        encode(into: &writer)
        return writer.data
    }
}

public protocol ProtobufDecodable {
    init(decoding data: Data) throws
}
