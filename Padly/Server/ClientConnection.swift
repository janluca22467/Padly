import Foundation
import Network

@MainActor
final class ClientConnection {
    let id = UUID()
    let address: String
    private let connection: NWConnection
    private unowned let server: WebServer
    private var buffer = Data()
    private var isWebSocket = false
    private var isClosed = false
    private var lastActivity = Date()
    private var watchdog: Task<Void, Never>?
    private(set) var deviceID: UUID?

    init(connection: NWConnection, address: String, server: WebServer) {
        self.connection = connection
        self.address = address
        self.server = server
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                switch state {
                case .failed, .cancelled: self?.close()
                default: break
                }
            }
        }
        connection.start(queue: .main)
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard let self else { return }
                let limit: TimeInterval = self.deviceID == nil ? 10 : 60
                if Date().timeIntervalSince(self.lastActivity) > limit { self.close() }
            }
        }
        receive()
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        watchdog?.cancel()
        connection.cancel()
        server.remove(self)
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            MainActor.assumeIsolated {
                guard let self, !self.isClosed else { return }
                if let data { self.buffer.append(data) }
                self.consume()
                if isComplete || error != nil {
                    self.close()
                } else if !self.isClosed {
                    self.receive()
                }
            }
        }
    }

    private func consume() {
        while !isClosed {
            if isWebSocket {
                switch WebSocketFrame.parse(buffer) {
                case .incomplete: return
                case .invalid: close()
                case let .complete(frame, consumed):
                    buffer = Data(buffer.dropFirst(consumed))
                    handle(frame)
                }
            } else {
                switch HTTPRequest.parse(buffer) {
                case .incomplete: return
                case .invalid: finish(HTTPResponse.text(400, "Bad Request").serialized(host: nil))
                case let .complete(request, consumed):
                    buffer = Data(buffer.dropFirst(consumed))
                    handle(request)
                }
                if !isWebSocket {
                    buffer = Data()
                    return
                }
            }
        }
    }

    private func handle(_ request: HTTPRequest) {
        if request.path == "/ws" {
            guard request.isWebSocketUpgrade, request.hasSameOrigin,
                  let host = request.headers["host"], NetworkPolicy.isAllowed(hostHeader: host),
                  let key = request.headers["sec-websocket-key"] else {
                finish(HTTPResponse.text(403, "Forbidden").serialized(host: nil))
                return
            }
            isWebSocket = true
            lastActivity = Date()
            write(HTTPResponse.webSocketAccept(key: key))
            return
        }
        finish(server.router.respond(to: request, client: address).serialized(host: request.headers["host"]))
    }

    private func handle(_ frame: WebSocketFrame) {
        switch frame.opcode {
        case .text:
            do {
                handle(try ClientMessage.parse(frame.payload))
            } catch {
                close()
            }
        case .ping:
            write(WebSocketFrame(opcode: .pong, payload: frame.payload).serialized())
        case .pong:
            break
        case .close, .binary, .continuation:
            close()
        }
    }

    private func handle(_ message: ClientMessage) {
        let service = server.service
        if case .auth(let token) = message {
            guard let device = service.registry.authenticate(token) else { return reject() }
            deviceID = device.id
            lastActivity = Date()
            sendState()
            server.connectionsChanged()
            return
        }
        guard let deviceID, service.registry.isValid(deviceID) else { return reject() }
        lastActivity = Date()
        switch message {
        case .auth:
            break
        case .ping:
            send(SimpleMessage(type: "pong"))
        case let .press(buttonID, requestID):
            Task { [weak self] in
                let result = await service.press(buttonID: buttonID, requestID: requestID)
                self?.send(result)
            }
        case .edit(let command):
            do {
                try service.edit(command)
                if case .pluginSettings = command { send(SimpleMessage(type: "saved")) }
            } catch {
                send(SimpleMessage(type: "notice", message: error.localizedDescription))
                sendState()
            }
        }
    }

    private func reject() {
        send(SimpleMessage(type: "unauthorized"))
        finish(WebSocketFrame(opcode: .close, payload: Data()).serialized())
    }

    func sendState() {
        guard let deviceID, let device = server.service.registry.devices.first(where: { $0.id == deviceID }) else { return }
        send(server.service.state(for: device))
    }

    func sendLive() {
        guard let deviceID, server.service.registry.isValid(deviceID) else { return }
        send(server.service.liveMessage())
    }

    private func send(_ message: some Encodable) {
        guard isWebSocket, !isClosed, let data = try? JSONEncoder().encode(message) else { return }
        write(WebSocketFrame(opcode: .text, payload: data).serialized())
    }

    private func write(_ data: Data) {
        connection.send(content: data, completion: .contentProcessed { _ in })
    }

    private func finish(_ data: Data) {
        guard !isClosed else { return }
        isClosed = true
        watchdog?.cancel()
        let connection = connection
        connection.send(content: data, isComplete: true, completion: .contentProcessed { _ in connection.cancel() })
        server.remove(self)
    }
}
