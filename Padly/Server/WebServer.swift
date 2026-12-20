import Foundation
import Network

@MainActor
final class WebServer {
    enum Status: Equatable {
        case stopped
        case starting
        case running(port: UInt16)
        case failed(String)
    }

    static let maximumConnections = 64

    static let connectionsPerAddress = 8

    let service: DeckService
    let router: Router
    var onStatusChange: (Status) -> Void = { _ in }
    var onConnectionsChange: (Set<UUID>) -> Void = { _ in }
    private var listener: NWListener?
    private var connections: [UUID: ClientConnection] = [:]
    private(set) var status = Status.stopped {
        didSet { onStatusChange(status) }
    }

    init(service: DeckService, router: Router) {
        self.service = service
        self.router = router
    }

    func start(port: UInt16) {
        stop()
        status = .starting
        guard let endpointPort = NWEndpoint.Port(rawValue: port) else {
            status = .failed("Ungültiger Port.")
            return
        }
        do {
            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            parameters.includePeerToPeer = false
            let listener = try NWListener(using: parameters, on: endpointPort)
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                MainActor.assumeIsolated {
                    guard let self, let listener, listener === self.listener else { return }
                    switch state {
                    case .ready:
                        self.status = .running(port: listener.port?.rawValue ?? port)
                    case .failed(let error), .waiting(let error):
                        self.status = .failed("Port \(port) ist nicht verfügbar (\(error.localizedDescription)).")
                    default:
                        break
                    }
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                MainActor.assumeIsolated { self?.accept(connection) }
            }
            self.listener = listener
            listener.start(queue: .main)
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        Array(connections.values).forEach { $0.close() }
        status = .stopped
    }

    func broadcastState() {
        connections.values.forEach { $0.sendState() }
    }

    func broadcastLive() {
        connections.values.forEach { $0.sendLive() }
    }

    func disconnect(deviceID: UUID) {
        connections.values.filter { $0.deviceID == deviceID }.forEach { $0.close() }
    }

    func remove(_ connection: ClientConnection) {
        guard connections.removeValue(forKey: connection.id) != nil else { return }
        connectionsChanged()
    }

    func connectionsChanged() {
        onConnectionsChange(Set(connections.values.compactMap(\.deviceID)))
    }

    private func accept(_ connection: NWConnection) {
        guard let address = Self.allowedAddress(connection.endpoint), connections.count < Self.maximumConnections,
              connections.values.filter({ $0.address == address }).count < Self.connectionsPerAddress else {
            connection.cancel()
            return
        }
        let client = ClientConnection(connection: connection, address: address, server: self)
        connections[client.id] = client
        client.start()
    }

    static func allowedAddress(_ endpoint: NWEndpoint) -> String? {
        guard case let .hostPort(host, _) = endpoint else { return nil }
        let bytes: [UInt8]
        switch host {
        case .ipv4(let address): bytes = Array(address.rawValue)
        case .ipv6(let address): bytes = Array(address.rawValue)
        default: return nil
        }
        guard NetworkPolicy.isAllowed(address: bytes) else { return nil }
        return bytes.map(String.init).joined(separator: ".")
    }
}
