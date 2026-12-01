import Foundation
import Testing

@testable import SutraCore
@testable import SutraIPC

@Suite("SutraIPC Contract Tests")
struct SutraIPCTests {
    @Test("IPC requests and status responses round-trip via Codable")
    func codableRoundTrip() throws {
        let rootID = UUID()
        let requests: [IPCRequest] = [
            .getStatus,
            .listScanRoots,
            .addScanRoot(path: "/Users/example/Documents"),
            .removeScanRoot(rootID: rootID),
            .startScan(rootID: rootID),
            .pauseProcessing,
            .resumeProcessing,
            .readActivity(limit: 25),
        ]

        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        for request in requests {
            let encoded = try encoder.encode(request)
            let decoded = try decoder.decode(IPCRequest.self, from: encoded)
            #expect(decoded == request)
        }

        let snapshot = RuntimeStatusSnapshot(
            helperState: .unavailable,
            databasePath: "/tmp/sutra.sqlite"
        )
        let response = IPCResponse.status(snapshot)
        let encodedResponse = try encoder.encode(response)
        let decodedResponse = try decoder.decode(IPCResponse.self, from: encodedResponse)
        #expect(decodedResponse == response)
    }
}
