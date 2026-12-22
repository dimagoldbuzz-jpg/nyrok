import Engine
import Network
import NetworkExtension

enum TunnelError: LocalizedError {
    case noConfig
    case noInterface
    case noAddress(String)

    var errorDescription: String? {
        switch self {
        case .noConfig: return "Нет настроек сервера"
        case .noInterface: return "iOS не выдала интерфейс туннеля"
        case .noAddress(let host): return "Не найден адрес сервера \(host)"
        }
    }
}

final class PacketTunnel: NEPacketTunnelProvider {
    private let queue = DispatchQueue(label: "nyrok.tunnel")
    private let monitor = NWPathMonitor()
    private var config = ""
    private var interface: String?
    private var wasOffline = false
    private var addresses: [String: String] = [:]
    private var restart: DispatchWorkItem?
    private let journal = Journal()

    override func startTunnel(options: [String: NSObject]?) async throws {
        do {
            guard let settings = (protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration,
                  let config = settings["config"] as? String else { throw TunnelError.noConfig }
            self.config = config
            journal.open()
            _ = try queue.sync { try Config.mapAddresses(config, resolve) }
            try await setTunnelNetworkSettings(network(dns: settings["dns"] as? String ?? "1.1.1.1", mtu: settings["mtu"] as? Int ?? Config.mtu))
            try queue.sync { try startEngine() }
            watchNetwork()
        } catch {
            journal.write(error.localizedDescription)
            throw NSError(domain: "Nyrok", code: 1, userInfo: [NSLocalizedDescriptionKey: error.localizedDescription])
        }
    }

    override func stopTunnel(with reason: NEProviderStopReason) async {
        monitor.cancel()
        queue.sync {
            restart?.cancel()
            _ = EngineStop(nil)
        }
        journal.write("Остановлен, причина \(reason.rawValue)")
    }

    override func handleAppMessage(_ messageData: Data) async -> Data? {
        messageData == Data("journal".utf8) ? journal.read() : Data(EngineVersion().utf8)
    }

    private func network(dns: String, mtu: Int) -> NEPacketTunnelNetworkSettings {
        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "127.0.0.1")
        let v4 = NEIPv4Settings(addresses: ["172.19.0.1"], subnetMasks: ["255.255.255.252"])
        v4.includedRoutes = [.default()]
        settings.ipv4Settings = v4
        let v6 = NEIPv6Settings(addresses: ["fd6e:7972:6f6b::1"], networkPrefixLengths: [126])
        v6.includedRoutes = [.default()]
        settings.ipv6Settings = v6
        let resolver = NEDNSSettings(servers: [dns])
        resolver.matchDomains = [""]
        settings.dnsSettings = resolver
        settings.mtu = NSNumber(value: mtu)
        return settings
    }

    private func startEngine() throws {
        guard let descriptor = tunnelDescriptor() else { throw TunnelError.noInterface }
        let ready = try Config.mapAddresses(config, resolve)
        let assets = Bundle.main.resourceURL?.appendingPathComponent("geo").path ?? ""
        var failure: NSError?
        EngineStart(journal.attach(to: ready), Int(descriptor), assets, &failure)
        if let failure { throw failure }
        journal.write("Запущен, Xray \(EngineVersion())")
    }

    private func watchNetwork() {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            guard path.status == .satisfied, let name = path.availableInterfaces.first(where: { $0.type != .other })?.name else {
                self.wasOffline = true
                return
            }
            let isChanged = self.interface != nil && (name != self.interface || self.wasOffline)
            self.interface = name
            self.wasOffline = false
            if isChanged { self.scheduleRestart(delay: 1) }
        }
        monitor.start(queue: queue)
    }

    private func scheduleRestart(delay: TimeInterval) {
        restart?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.reasserting = true
            _ = EngineStop(nil)
            do {
                try self.startEngine()
                self.reasserting = false
            } catch {
                self.journal.write(error.localizedDescription)
                if delay < 16 {
                    self.scheduleRestart(delay: delay * 2)
                } else {
                    self.cancelTunnelWithError(error)
                }
            }
        }
        restart = work
        queue.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func resolve(_ host: String) throws -> String {
        guard let address = addresses[host] ?? lookup(host, AF_INET) ?? lookup(host, AF_INET6) else { throw TunnelError.noAddress(host) }
        addresses[host] = address
        return lookup(address, AF_UNSPEC) ?? address
    }

    private func lookup(_ host: String, _ family: Int32) -> String? {
        var hints = addrinfo()
        hints.ai_family = family
        hints.ai_socktype = SOCK_STREAM
        hints.ai_flags = family == AF_UNSPEC ? AI_DEFAULT : 0
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &list) == 0, let first = list else { return nil }
        defer { freeaddrinfo(list) }
        var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        guard getnameinfo(first.pointee.ai_addr, first.pointee.ai_addrlen, &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 else { return nil }
        return String(cString: buffer)
    }

    private func tunnelDescriptor() -> Int32? {
        var buffer = [CChar](repeating: 0, count: Int(IFNAMSIZ))
        return (0...1024).first { descriptor in
            var length = socklen_t(buffer.count)
            return getsockopt(descriptor, 2, 2, &buffer, &length) == 0 && String(cString: buffer).hasPrefix("utun")
        }
    }
}
