import Foundation
import SutraCore

/// Async typed XPC client used by `Sutra.app` and `sutra` CLI to talk to `SutraBackground`.
public struct SutraXPCClient: Sendable {
    public enum Target: Sendable {
        case machService(String)
        case endpoint(NSXPCListenerEndpoint)
    }

    private let target: Target
    private let timeout: Duration

    public init(
        machServiceName: String = SutraIdentity.xpcMachServiceName,
        timeout: Duration = .seconds(15)
    ) {
        self.target = .machService(machServiceName)
        self.timeout = timeout
    }

    public init(
        endpoint: NSXPCListenerEndpoint,
        timeout: Duration = .seconds(5)
    ) {
        self.target = .endpoint(endpoint)
        self.timeout = timeout
    }

    /// Sends a typed `IPCRequest` and waits for the decoded `IPCResponse`, enforcing a bounded timeout.
    public func send(_ request: IPCRequest) async throws -> IPCResponse {
        let requestData = try IPCWireCodec.encodeRequest(request)
        return try await sendRawEnvelopeData(requestData)
    }

    /// Sends a typed `IPCRequest` over XPC when reachable, falling back to a local
    /// writer-lease operation strictly when the helper service is unavailable (`ADR-012`).
    public func sendWithFallback(
        _ request: IPCRequest,
        localFallback: () async throws -> IPCResponse
    ) async throws -> IPCResponse {
        let response: IPCResponse
        do {
            response = try await send(request)
        } catch let error as SutraError where error.code == .ipcUnavailable {
            response = try await localFallback()
        }

        if case .failure(let code, let message) = response {
            throw SutraError(code: code, userMessage: message)
        }
        return response
    }

    /// Probes helper reachability cleanly with a short timeout, returning `nil` when unavailable.
    public func probeStatus(timeout: Duration = .milliseconds(450)) async -> RuntimeStatusSnapshot?
    {
        let probeClient = SutraXPCClient(target: target, timeout: timeout)
        guard let response = try? await probeClient.send(.getStatus) else {
            return nil
        }
        if case .status(let snapshot) = response {
            return snapshot
        }
        return nil
    }

    private init(target: Target, timeout: Duration) {
        self.target = target
        self.timeout = timeout
    }

    func sendRawEnvelopeData(_ requestData: Data) async throws -> IPCResponse {
        let connection: NSXPCConnection =
            switch target {
            case .machService(let name):
                NSXPCConnection(machServiceName: name)
            case .endpoint(let endpoint):
                NSXPCConnection(listenerEndpoint: endpoint)
            }

        connection.remoteObjectInterface = NSXPCInterface(with: SutraXPCHelperProtocol.self)
        connection.resume()

        let box = XPCReplyBox(connection: connection)

        let rawResponse: Data = try await withCheckedThrowingContinuation { continuation in
            box.installContinuation(continuation)

            let proxy =
                connection.remoteObjectProxyWithErrorHandler { error in
                    box.finish(
                        with: .failure(
                            SutraError(
                                code: .ipcUnavailable,
                                userMessage:
                                    "SutraBackground helper is unavailable over XPC.",
                                diagnosticDetail: error.localizedDescription
                            )
                        )
                    )
                } as? SutraXPCHelperProtocol

            guard let proxy else {
                box.finish(
                    with: .failure(
                        SutraError(
                            code: .ipcUnavailable,
                            userMessage: "Unable to create XPC proxy for SutraBackground."
                        )
                    )
                )
                return
            }

            let timeoutTask = Task {
                try? await Task.sleep(for: timeout)
                guard !Task.isCancelled else { return }
                box.finish(
                    with: .failure(
                        SutraError(
                            code: .ipcUnavailable,
                            userMessage: "Timed out waiting for SutraBackground response."
                        )
                    )
                )
            }
            box.installTimeoutTask(timeoutTask)

            proxy.sendRequest(requestData) { replyData in
                box.finish(with: .success(replyData))
            }
        }

        return try IPCWireCodec.decodeResponse(rawResponse)
    }
}

private final class XPCReplyBox: @unchecked Sendable {
    private let lock = NSLock()
    private var connection: NSXPCConnection?
    private var continuation: CheckedContinuation<Data, any Error>?
    private var timeoutTask: Task<Void, Never>?
    private var didFinish = false

    init(connection: NSXPCConnection) {
        self.connection = connection
    }

    func installContinuation(_ continuation: CheckedContinuation<Data, any Error>) {
        lock.lock()
        self.continuation = continuation
        lock.unlock()
    }

    func installTimeoutTask(_ task: Task<Void, Never>) {
        lock.lock()
        if didFinish {
            task.cancel()
        } else {
            self.timeoutTask = task
        }
        lock.unlock()
    }

    func finish(with result: Result<Data, any Error>) {
        lock.lock()
        guard !didFinish else {
            lock.unlock()
            return
        }
        didFinish = true
        let continuation = self.continuation
        self.continuation = nil
        let timeoutTask = self.timeoutTask
        self.timeoutTask = nil
        let connection = self.connection
        self.connection = nil
        lock.unlock()

        timeoutTask?.cancel()
        connection?.invalidate()

        switch result {
        case .success(let data):
            continuation?.resume(returning: data)
        case .failure(let error):
            continuation?.resume(throwing: error)
        }
    }
}
