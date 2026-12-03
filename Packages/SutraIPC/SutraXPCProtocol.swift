import Foundation
import SutraCore

/// Wire-level Objective-C XPC interface hosted by `SutraBackground` (`ADR-011`, `ADR-012`).
///
/// Only versioned JSON-encoded `IPCRequest` and `IPCResponse` envelopes cross this boundary;
/// raw SQL, shell commands, and arbitrary paths are rejected by `IPCWireCodec`.
@objc public protocol SutraXPCHelperProtocol {
    func sendRequest(
        _ requestEnvelopeData: Data, withReply reply: @escaping @Sendable (Data) -> Void)
}

/// Async handler implemented by `SutraBackground` (and in-memory test doubles).
public protocol IPCRequestHandling: Sendable {
    func handle(_ request: IPCRequest) async -> IPCResponse
}

/// Versioned request envelope transferred over XPC.
public struct IPCWireRequestEnvelope: Sendable, Codable, Equatable {
    public let contractVersion: Int
    public let request: IPCRequest

    public init(contractVersion: Int = IPCContractVersion.current, request: IPCRequest) {
        self.contractVersion = contractVersion
        self.request = request
    }
}

/// Versioned response envelope transferred over XPC.
public struct IPCWireResponseEnvelope: Sendable, Codable, Equatable {
    public let contractVersion: Int
    public let response: IPCResponse

    public init(contractVersion: Int = IPCContractVersion.current, response: IPCResponse) {
        self.contractVersion = contractVersion
        self.response = response
    }
}

/// Shared encoder/decoder enforcing IPC contract version checks on every XPC call.
public enum IPCWireCodec {
    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    public static func encodeRequest(
        _ request: IPCRequest,
        contractVersion: Int = IPCContractVersion.current
    ) throws -> Data {
        let envelope = IPCWireRequestEnvelope(contractVersion: contractVersion, request: request)
        return try makeEncoder().encode(envelope)
    }

    public static func decodeRequest(_ data: Data) throws -> IPCRequest {
        let envelope: IPCWireRequestEnvelope
        do {
            envelope = try makeDecoder().decode(IPCWireRequestEnvelope.self, from: data)
        } catch {
            throw SutraError(
                code: .invalidInput,
                userMessage: "Received malformed IPC request payload.",
                diagnosticDetail: error.localizedDescription
            )
        }

        guard envelope.contractVersion == IPCContractVersion.current else {
            throw SutraError(
                code: .ipcVersionMismatch,
                userMessage:
                    "IPC schema mismatch (client v\(envelope.contractVersion), helper v\(IPCContractVersion.current)). Restart Sutra to align helper versions."
            )
        }
        return envelope.request
    }

    public static func encodeResponse(
        _ response: IPCResponse,
        contractVersion: Int = IPCContractVersion.current
    ) -> Data {
        let envelope = IPCWireResponseEnvelope(contractVersion: contractVersion, response: response)
        if let encoded = try? makeEncoder().encode(envelope) {
            return encoded
        }
        let fallback = IPCWireResponseEnvelope(
            contractVersion: contractVersion,
            response: .failure(
                code: .internalFailure,
                message: "Failed to encode IPC response envelope."
            )
        )
        return (try? makeEncoder().encode(fallback)) ?? Data()
    }

    public static func decodeResponse(_ data: Data) throws -> IPCResponse {
        let envelope: IPCWireResponseEnvelope
        do {
            envelope = try makeDecoder().decode(IPCWireResponseEnvelope.self, from: data)
        } catch {
            throw SutraError(
                code: .ipcUnavailable,
                userMessage: "Received unreadable IPC response from SutraBackground.",
                diagnosticDetail: error.localizedDescription
            )
        }

        guard envelope.contractVersion == IPCContractVersion.current else {
            throw SutraError(
                code: .ipcVersionMismatch,
                userMessage:
                    "IPC response schema mismatch (received v\(envelope.contractVersion), expected v\(IPCContractVersion.current))."
            )
        }
        return envelope.response
    }
}
