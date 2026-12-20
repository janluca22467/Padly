import AppKit
import ApplicationServices
import Observation

@MainActor
@Observable
final class AppModel {
    static let defaultPort = 8787

    let store: ConfigStore
    let registry: TokenRegistry
    let gate = PairingGate()
    let plugins: PluginManager
    private(set) var serverStatus = WebServer.Status.stopped
    private(set) var connectedDevices: Set<UUID> = []
    private(set) var addresses: [String] = []
    private(set) var hasAccessibility = AXIsProcessTrusted()
    var notice: String?
    var pendingPluginURL: URL?
    var selectedTab = "keys"

    var editingLocked: Bool {
        didSet {
            defaults.set(editingLocked, forKey: "editingLocked")
            server?.broadcastState()
        }
    }

    var port: Int {
        didSet { defaults.set(port, forKey: "port") }
    }

    var hasFinishedOnboarding: Bool {
        didSet { defaults.set(hasFinishedOnboarding, forKey: "onboarded") }
    }

    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private var server: WebServer?
    @ObservationIgnored private var monitor: Task<Void, Never>?

    init() {
        let testing = AppDelegate.isTesting
        let directory = testing ? URL.temporaryDirectory.appending(path: "PadlyHost-\(UUID().uuidString)") : ConfigStore.defaultDirectory
        store = ConfigStore(directory: directory)
        registry = TokenRegistry(storage: testing ? MemoryStorage() : KeychainStorage())
        plugins = PluginManager(
            directory: directory,
            executable: Bundle.main.executableURL!,
            appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0",
            system: MacSystemAccess(),
            secrets: { id in testing ? MemoryStorage() as SecretStorage : KeychainStorage(account: "plugin.\(id)") }
        )
        editingLocked = defaults.bool(forKey: "editingLocked")
        let saved = defaults.integer(forKey: "port")
        port = (1024...65535).contains(saved) ? saved : Self.defaultPort
        hasFinishedOnboarding = defaults.bool(forKey: "onboarded")
    }

    var url: String? {
        guard case .running(let port) = serverStatus, let address = addresses.first else { return nil }
        return "http://\(address):\(port)"
    }

    func start() {
        let service = DeckService(store: store, registry: registry, gate: gate, performer: ActionRunner(plugins: plugins), plugins: plugins) { [weak self] in
            self?.editingLocked ?? true
        }
        let router = Router(service: service, asset: Assets.data, symbol: SymbolRenderer.png)
        let server = WebServer(service: service, router: router)
        server.onStatusChange = { [weak self] status in
            self?.serverStatus = status
            self?.refreshAddresses()
        }
        server.onConnectionsChange = { [weak self] devices in
            self?.connectedDevices = devices
        }
        store.onChange = { [weak server] in server?.broadcastState() }
        plugins.onStructureChange = { [weak server] in server?.broadcastState() }
        plugins.onStateChange = { [weak server] in server?.broadcastLive() }
        signal(SIGPIPE, SIG_IGN)
        plugins.startAll()
        self.server = server
        server.start(port: UInt16(port))
        monitor = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                self?.refreshEnvironment()
            }
        }
    }

    func restartServer() {
        server?.start(port: UInt16(port))
    }

    func refreshEnvironment() {
        let trusted = AXIsProcessTrusted()
        if trusted != hasAccessibility {
            hasAccessibility = trusted
            server?.broadcastState()
        }
        refreshAddresses()
        if case .failed = serverStatus { restartServer() }
    }

    func refreshAddresses() {
        let current = NetworkPolicy.localAddresses()
        if current != addresses { addresses = current }
    }

    func requestAccessibility() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func revoke(_ device: PairedDevice) {
        registry.revoke(device.id)
        server?.disconnect(deviceID: device.id)
    }

    func edit(_ change: (inout DeckConfig) throws -> Void) {
        do {
            try store.apply(change)
            notice = nil
        } catch {
            notice = error.localizedDescription
        }
    }
}

final class MemoryStorage: SecretStorage {
    private var stored: Data?

    func read() throws -> Data? { stored }

    func write(_ data: Data) throws { stored = data }
}
