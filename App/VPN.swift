import NetworkExtension
import SwiftUI

@MainActor
final class VPN: ObservableObject {
    enum State { case off, connecting, on, stopping }

    @Published private(set) var state: State = .off
    @Published private(set) var since: Date?
    @Published var problem: String?

    private var manager: NETunnelProviderManager?
    private var observer: NSObjectProtocol?
    private var wasAsked = false
    private var isSwitching = false

    init() {
        #if DEBUG
        if Demo.isOn {
            state = Demo.isConnected ? .on : .off
            since = Demo.isConnected ? Date().addingTimeInterval(-761) : nil
            return
        }
        #endif
        observer = NotificationCenter.default.addObserver(forName: .NEVPNStatusDidChange, object: nil, queue: .main) { [weak self] note in
            let connection = note.object as? NEVPNConnection
            Task { @MainActor in self?.changed(connection) }
        }
        Task {
            try? await prepare()
            changed(manager?.connection)
        }
    }

    private static var extensionID: String? {
        guard let folder = Bundle.main.builtInPlugInsURL,
              let items = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return nil }
        return items.first { $0.pathExtension == "appex" }.flatMap { Bundle(url: $0)?.bundleIdentifier }
    }

    private func prepare() async throws {
        if manager == nil { manager = try await NETunnelProviderManager.loadAllFromPreferences().first }
    }

    func isIdle() async -> Bool {
        try? await prepare()
        let status = manager?.connection.status ?? .disconnected
        return state == .off && (status == .disconnected || status == .invalid)
    }

    func toggle(_ server: Server?, _ options: Options) async {
        switch state {
        case .off: await connect(server, options)
        case .stopping: break
        case .connecting, .on: await disconnect()
        }
    }

    func disconnect() async {
        wasAsked = false
        if let manager, manager.isOnDemandEnabled {
            manager.isOnDemandEnabled = false
            try? await manager.saveToPreferences()
        }
        manager?.connection.stopVPNTunnel()
    }

    func connect(_ server: Server?, _ options: Options) async {
        guard let server else { return }
        problem = nil
        state = .connecting
        do {
            let defaults = UserDefaults.standard
            let config = try Config.build(server: server, options: options)
            guard let extensionID = VPN.extensionID else { throw Failure.noModule }
            try await prepare()
            let manager = self.manager ?? NETunnelProviderManager()
            let settings = NETunnelProviderProtocol()
            settings.providerBundleIdentifier = extensionID
            settings.serverAddress = server.host
            settings.providerConfiguration = ["config": config, "dns": options.resolver.address, "mtu": options.mtu]
            settings.includeAllNetworks = defaults.bool(forKey: Key.everything)
            settings.excludeLocalNetworks = defaults.object(forKey: Key.hidesLocal) as? Bool ?? true
            if #available(iOS 16.4, *) { settings.excludeAPNs = defaults.object(forKey: Key.hidesPush) as? Bool ?? true }
            manager.protocolConfiguration = settings
            manager.localizedDescription = "Nyrok"
            manager.isEnabled = true
            manager.onDemandRules = [NEOnDemandRuleConnect()]
            manager.isOnDemandEnabled = defaults.bool(forKey: Key.onDemand)
            try await manager.saveToPreferences()
            try await manager.loadFromPreferences()
            self.manager = manager
            wasAsked = true
            state = .connecting
            try manager.connection.startVPNTunnel()
        } catch {
            wasAsked = false
            state = .off
            problem = VPN.explain(error)
        }
    }

    func move(to server: Server, _ options: Options) async {
        guard state == .on || state == .connecting, let connection = manager?.connection else { return }
        isSwitching = true
        state = .connecting
        await disconnect()
        for _ in 0..<50 where connection.status != .disconnected { try? await Task.sleep(nanoseconds: 100_000_000) }
        isSwitching = false
        await connect(server, options)
    }

    func journal() async -> String? {
        guard let session = manager?.connection as? NETunnelProviderSession, session.status == .connected else { return nil }
        return await withCheckedContinuation { continuation in
            do {
                try session.sendProviderMessage(Data("journal".utf8)) { continuation.resume(returning: $0.map { String(decoding: $0, as: UTF8.self) }) }
            } catch {
                continuation.resume(returning: nil)
            }
        }
    }

    private func changed(_ connection: NEVPNConnection?) {
        guard let connection, connection === manager?.connection, !isSwitching else { return }
        switch connection.status {
        case .connected:
            state = .on
            since = connection.connectedDate ?? Date()
        case .connecting, .reasserting:
            state = .connecting
        case .disconnecting:
            state = .stopping
        default:
            state = .off
            since = nil
            guard wasAsked else { return }
            wasAsked = false
            connection.fetchLastDisconnectError { [weak self] error in
                Task { @MainActor in self?.problem = error.map(VPN.explain) ?? "Соединение закрыто" }
            }
        }
    }

    enum Failure: LocalizedError {
        case noModule
        var errorDescription: String? { "В приложении нет VPN-модуля. При подписи не удаляй расширения" }
    }

    static func explain(_ error: Error) -> String {
        let error = error as NSError
        let code = "\(error.domain) \(error.code)"
        if error.domain == "Nyrok" || error is Failure || error is LinkError { return error.localizedDescription }
        if error.domain == NEVPNErrorDomain, error.code == NEVPNError.configurationReadWriteFailed.rawValue {
            return "iOS не дала создать VPN. Либо ты отказал в разрешении, либо в профиле нет прав. \(code)"
        }
        if error.domain == NEVPNConnectionErrorDomain {
            return "VPN-модуль не запустился. Возможно, профиль ему не подходит. \(code)"
        }
        return "\(error.localizedDescription) \(code)"
    }
}
