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
            .search(
                SearchQuery(rawQuery: "type:pdf invoice", terms: ["invoice"], typeFilter: "pdf")),
            .readActivity(limit: 25),
            .moveToTrash(fileIDs: [rootID]),
            .restoreOperation(operationID: rootID, allowCollisionRename: false),
            .retryFailedJobs,
            .analyzeDuplicates(rootID: rootID, forceRecompute: false),
            .analyzeOrganizer(rootID: nil),
            .addTag(fileID: rootID, tag: "finance", source: "manual"),
            .removeTag(fileID: rootID, tag: "finance"),
            .upsertSmartCollection(
                SmartCollection(name: "Recent PDFs", rawQuery: "type:pdf")
            ),
            .deleteSmartCollection(id: rootID),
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
        let searchQuery = SearchQuery(
            rawQuery: "invoice type:pdf", terms: ["invoice"], typeFilter: "pdf")
        let searchResponse = SearchResponse(
            query: searchQuery,
            results: [],
            totalMatchedCount: 0,
            durationMilliseconds: 1.5
        )
        let responses: [IPCResponse] = [
            .status(snapshot),
            .scanRoots([]),
            .searchResults(searchResponse),
            .tags([FileTagRecord(fileID: rootID, tag: "finance", source: "manual")]),
            .smartCollections([SmartCollection(name: "Recent PDFs", rawQuery: "type:pdf")]),
        ]
        for response in responses {
            let encodedResponse = try encoder.encode(response)
            let decodedResponse = try decoder.decode(IPCResponse.self, from: encodedResponse)
            #expect(decodedResponse == response)
        }
    }

    @Test("Anonymous XPC server and client round-trip typed requests and reject bad versions")
    func xpcRoundTripAndVersionGuard() async throws {
        struct EchoHandler: IPCRequestHandling {
            func handle(_ request: IPCRequest) async -> IPCResponse {
                switch request {
                case .getStatus:
                    return .status(
                        RuntimeStatusSnapshot(
                            helperState: .running,
                            databasePath: "/tmp/sutra.sqlite",
                            isIndexingPaused: false,
                            scanRootCount: 2,
                            indexedFileCount: 15
                        )
                    )
                case .pauseProcessing:
                    return .acknowledged(contractVersion: IPCContractVersion.current)
                default:
                    return .failure(
                        code: .unsupportedOperation, message: "Not handled in echo stub")
                }
            }
        }

        let server = SutraXPCServer(anonymousWithHandler: EchoHandler())
        server.resume()
        defer { server.invalidate() }

        let client = SutraXPCClient(endpoint: server.endpoint)
        let statusResponse = try await client.send(.getStatus)
        guard case .status(let snapshot) = statusResponse else {
            Issue.record("Expected .status response over XPC")
            return
        }
        #expect(snapshot.helperState == .running)
        #expect(snapshot.scanRootCount == 2)
        #expect(snapshot.indexedFileCount == 15)

        let pauseResponse = try await client.send(.pauseProcessing)
        #expect(pauseResponse == .acknowledged(contractVersion: IPCContractVersion.current))

        // Contract version mismatch must be rejected with .ipcVersionMismatch.
        let badVersionPayload = try IPCWireCodec.encodeRequest(.getStatus, contractVersion: 999)
        let mismatchResponse = try await client.sendRawEnvelopeData(badVersionPayload)
        #expect(
            mismatchResponse
                == .failure(
                    code: .ipcVersionMismatch,
                    message:
                        "IPC schema mismatch (client v999, helper v\(IPCContractVersion.current)). Restart Sutra to align helper versions."
                )
        )

        // Probe against an unreachable Mach service degrades cleanly to nil.
        let missingClient = SutraXPCClient(machServiceName: "dev.sutra.nonexistent.xpc.\(UUID())")
        let probe = await missingClient.probeStatus(timeout: .milliseconds(150))
        #expect(probe == nil)

        // Unreachable helper falls back cleanly, while live helper domain errors propagate without bypassing XPC.
        var fallbackInvoked = false
        let fallbackResponse = try await missingClient.sendWithFallback(.pauseProcessing) {
            fallbackInvoked = true
            return .acknowledged(contractVersion: IPCContractVersion.current)
        }
        #expect(fallbackInvoked)
        #expect(fallbackResponse == .acknowledged(contractVersion: IPCContractVersion.current))

        var bypassAttempted = false
        do {
            _ = try await client.sendWithFallback(.listScanRoots) {
                bypassAttempted = true
                return .scanRoots([])
            }
            Issue.record("Expected live helper .failure to throw SutraError without falling back")
        } catch let error as SutraError {
            #expect(error.code == .unsupportedOperation)
            #expect(!bypassAttempted)
        }
    }
}
