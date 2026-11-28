import Foundation
import Network

/// Length-prefixed (4-byte big-endian) TCP frame transport over `NWConnection`.
public final class NearbyConnectionTransport: @unchecked Sendable {
    public let connection: NWConnection
    private let queue = DispatchQueue(label: "com.quicksharemac.transport", qos: .userInitiated)

    public init(connection: NWConnection) {
        self.connection = connection
    }

    public func start() async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            connection.stateUpdateHandler = { [connection] state in
                switch state {
                case .ready:
                    connection.stateUpdateHandler = nil
                    cont.resume()
                case .failed(let err):
                    connection.stateUpdateHandler = nil
                    cont.resume(throwing: err)
                case .cancelled:
                    connection.stateUpdateHandler = nil
                    cont.resume(throwing: CancellationError())
                default:
                    break
                }
            }
            connection.start(queue: queue)
        }
    }

    public func close() {
        connection.cancel()
    }

    public func sendPacket(_ payload: Data) async throws {
        var framed = Data(capacity: 4 + payload.count)
        var lengthBE = UInt32(payload.count).bigEndian
        withUnsafeBytes(of: &lengthBE) { framed.append(contentsOf: $0) }
        framed.append(payload)

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            connection.send(content: framed, completion: .contentProcessed { error in
                if let error {
                    cont.resume(throwing: error)
                } else {
                    cont.resume()
                }
            })
        }
    }

    /// Enqueues a packet onto `NWConnection` using `SendPipelineGate` so up to `limit`
    /// packets are buffered in-flight simultaneously without stalling between chunks.
    public func sendPacketPipelined(_ payload: Data, gate: SendPipelineGate) async throws {
        try await gate.acquire()
        var framed = Data(capacity: 4 + payload.count)
        var lengthBE = UInt32(payload.count).bigEndian
        withUnsafeBytes(of: &lengthBE) { framed.append(contentsOf: $0) }
        framed.append(payload)
        connection.send(content: framed, completion: .contentProcessed { error in
            Task {
                await gate.release(error: error)
            }
        })
    }

    public func receivePacket() async throws -> Data {
        let lenData = try await receiveExact(4)
        let length = lenData.withUnsafeBytes { ptr -> UInt32 in
            UInt32(bigEndian: ptr.load(as: UInt32.self))
        }
        guard length > 0, length < 32 * 1024 * 1024 else {
            throw NSError(domain: "NearbyTransport", code: -1, userInfo: [NSLocalizedDescriptionKey: "Invalid frame length: \(length)"])
        }
        return try await receiveExact(Int(length))
    }

    private func receiveExact(_ count: Int) async throws -> Data {
        var accumulated = Data()
        accumulated.reserveCapacity(count)
        while accumulated.count < count {
            let needed = count - accumulated.count
            let chunk = try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Data, Error>) in
                connection.receive(minimumIncompleteLength: 1, maximumLength: needed) { data, _, isComplete, error in
                    if let error {
                        cont.resume(throwing: error)
                        return
                    }
                    if let data, !data.isEmpty {
                        cont.resume(returning: data)
                    } else if isComplete {
                        cont.resume(throwing: EOFError())
                    } else {
                        cont.resume(returning: Data())
                    }
                }
            }
            accumulated.append(chunk)
        }
        return accumulated
    }
}

public struct EOFError: Error {}

public actor SendPipelineGate {
    private let limit: Int
    private var inFlight: Int = 0
    private var waiters: [CheckedContinuation<Void, Error>] = []
    private var drainWaiters: [CheckedContinuation<Void, Error>] = []
    private var firstError: Error?

    public init(limit: Int = 4) {
        self.limit = limit
    }

    public func acquire() async throws {
        if let err = firstError { throw err }
        if inFlight < limit {
            inFlight += 1
            return
        }
        try await withCheckedThrowingContinuation { cont in
            waiters.append(cont)
        }
    }

    public func release(error: Error?) {
        if let error, firstError == nil {
            firstError = error
        }
        inFlight -= 1
        if let err = firstError {
            let w = waiters; waiters.removeAll()
            for c in w { c.resume(throwing: err) }
            if inFlight == 0 {
                let d = drainWaiters; drainWaiters.removeAll()
                for c in d { c.resume(throwing: err) }
            }
            return
        }
        if !waiters.isEmpty {
            inFlight += 1
            let next = waiters.removeFirst()
            next.resume()
        } else if inFlight == 0 {
            let d = drainWaiters; drainWaiters.removeAll()
            for c in d { c.resume() }
        }
    }

    public func drain() async throws {
        if let err = firstError { throw err }
        if inFlight == 0 { return }
        try await withCheckedThrowingContinuation { cont in
            drainWaiters.append(cont)
        }
    }
}
