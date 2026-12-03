import Foundation
import SutraCore

/// Hosts `NSXPCListener` for `SutraBackground` and dispatches typed requests through `IPCWireCodec`.
public final class SutraXPCServer: NSObject, NSXPCListenerDelegate, @unchecked Sendable {
    private let listener: NSXPCListener
    private let handler: any IPCRequestHandling
    private let logger = SutraLogger(category: .ipc)

    public var endpoint: NSXPCListenerEndpoint {
        listener.endpoint
    }

    /// Creates a server bound to a launchd Mach service name (`SutraIdentity.xpcMachServiceName`).
    public init(machServiceName: String, handler: any IPCRequestHandling) {
        self.listener = NSXPCListener(machServiceName: machServiceName)
        self.handler = handler
        super.init()
        self.listener.delegate = self
    }

    /// Creates an anonymous XPC server suitable for in-process or isolated unit tests.
    public init(anonymousWithHandler handler: any IPCRequestHandling) {
        self.listener = NSXPCListener.anonymous()
        self.handler = handler
        super.init()
        self.listener.delegate = self
    }

    public func resume() {
        listener.resume()
        logger.info("XPC listener resumed")
    }

    public func invalidate() {
        listener.invalidate()
        logger.info("XPC listener invalidated")
    }

    public func listener(
        _ listener: NSXPCListener,
        shouldAcceptNewConnection newConnection: NSXPCConnection
    ) -> Bool {
        let interface = NSXPCInterface(with: SutraXPCHelperProtocol.self)
        newConnection.exportedInterface = interface
        newConnection.exportedObject = XPCExportedObject(handler: handler)
        newConnection.interruptionHandler = { [logger] in
            logger.info("XPC client connection interrupted")
        }
        newConnection.invalidationHandler = { [logger] in
            logger.info("XPC client connection invalidated")
        }
        newConnection.resume()
        return true
    }
}

private final class XPCExportedObject: NSObject, SutraXPCHelperProtocol, @unchecked Sendable {
    private let handler: any IPCRequestHandling

    init(handler: any IPCRequestHandling) {
        self.handler = handler
    }

    func sendRequest(
        _ requestEnvelopeData: Data,
        withReply reply: @escaping @Sendable (Data) -> Void
    ) {
        Task {
            let response: IPCResponse
            do {
                let request = try IPCWireCodec.decodeRequest(requestEnvelopeData)
                response = await handler.handle(request)
            } catch let error as SutraError {
                response = .failure(code: error.code, message: error.userMessage)
            } catch {
                response = .failure(
                    code: .internalFailure,
                    message: "Unexpected helper IPC error: \(error.localizedDescription)"
                )
            }
            let encoded = IPCWireCodec.encodeResponse(response)
            reply(encoded)
        }
    }
}
