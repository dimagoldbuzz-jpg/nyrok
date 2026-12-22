import Engine
import Foundation
import Network

enum Ping: Equatable {
    case measuring
    case value(Int)
    case lost
    case unknown
}

@MainActor
final class Pinger: ObservableObject {
    @Published private(set) var results: [String: Ping] = [:]
    @Published private(set) var settled: [String: Ping] = [:]
    @Published private(set) var isBusy = false

    private var fresh: [String: Ping] = [:]
    private var queue: [Server] = []
    private var active: Set<String> = []
    private var running = 0
    private var round = 0
    private var kind = PingKind.current
    private var isFlushing = false

    func measure(_ servers: [Server], again: Bool = false) {
        #if DEBUG
        if Demo.isOn { results = Demo.pings; settled = results; return }
        #endif
        let wanted = PingKind.current
        if wanted != kind {
            kind = wanted
            round += 1
            queue = []
            active = []
            fresh = [:]
            results = [:]
        }
        let list = servers.filter { !active.contains($0.id) && (again || results[$0.id] == nil) }
        guard !list.isEmpty else { return }
        for server in list {
            active.insert(server.id)
            if results[server.id] == nil || again { fresh[server.id] = .measuring }
        }
        queue += list
        isBusy = true
        publish()
        pump()
    }

    func fastest(of servers: [Server]) async -> Server? {
        let list = Array(servers.prefix(60))
        measure(list)
        for _ in 0..<60 where list.contains(where: { active.contains($0.id) }) { try? await Task.sleep(nanoseconds: 200_000_000) }
        publish()
        return best(of: servers)
    }

    func best(of servers: [Server]) -> Server? {
        servers.compactMap { server -> (Server, Int)? in
            guard case .value(let time) = results[server.id] else { return nil }
            return (server, time)
        }.min { $0.1 < $1.1 }?.0
    }

    private func pump() {
        let limit = kind == .proxy ? 8 : 32
        while running < limit, !queue.isEmpty {
            let server = queue.removeFirst()
            let kind = self.kind
            let round = self.round
            running += 1
            Task {
                let ping = await Pinger.run(kind, server)
                running -= 1
                if round == self.round {
                    active.remove(server.id)
                    fresh[server.id] = ping
                    flush()
                }
                pump()
            }
        }
    }

    private func flush() {
        guard !isFlushing else { return }
        isFlushing = true
        Task {
            try? await Task.sleep(nanoseconds: 250_000_000)
            isFlushing = false
            publish()
        }
    }

    private func publish() {
        if !fresh.isEmpty {
            results.merge(fresh) { _, new in new }
            fresh = [:]
        }
        if active.isEmpty {
            if isBusy { isBusy = false }
            if settled != results { settled = results }
        }
    }

    nonisolated static func run(_ kind: PingKind, _ server: Server) async -> Ping {
        switch kind {
        case .proxy: return await through(server)
        case .tcp: return server.usesUDP ? await through(server) : await connect(server.host, server.port)
        case .icmp: return await echo(server.host)
        }
    }

    nonisolated private static func background(_ work: @escaping () -> Ping) async -> Ping {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { continuation.resume(returning: work()) }
        }
    }

    nonisolated static func through(_ server: Server) async -> Ping {
        await background {
            guard let config = try? Config.probe(server: server, interface: Interface.shared.name) else { return .lost }
            var spent = 0
            var failure: NSError?
            let isAlive = EngineProbe(config, "http://www.gstatic.com/generate_204", 6000, &spent, &failure)
            return isAlive && spent > 0 ? .value(spent) : .lost
        }
    }

    nonisolated static func connect(_ host: String, _ port: Int) async -> Ping {
        guard let port = NWEndpoint.Port(rawValue: UInt16(clamping: port)) else { return .lost }
        let parameters = NWParameters.tcp
        parameters.prohibitedInterfaceTypes = [.other]
        let connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: parameters)
        let queue = DispatchQueue(label: "nyrok.ping")
        return await withCheckedContinuation { continuation in
            var finished = false
            func finish(_ ping: Ping) {
                guard !finished else { return }
                finished = true
                connection.stateUpdateHandler = nil
                connection.cancel()
                continuation.resume(returning: ping)
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    connection.requestEstablishmentReport(queue: queue) { report in
                        let time = report?.handshakes.first?.handshakeDuration ?? report?.duration ?? 0
                        finish(.value(max(1, Int(time * 1000))))
                    }
                case .failed: finish(.lost)
                default: break
                }
            }
            queue.asyncAfter(deadline: .now() + 4) { finish(.lost) }
            connection.start(queue: queue)
        }
    }

    nonisolated static func echo(_ host: String) async -> Ping {
        await background {
            var hints = addrinfo()
            hints.ai_family = AF_INET
            hints.ai_socktype = SOCK_DGRAM
            var list: UnsafeMutablePointer<addrinfo>?
            guard getaddrinfo(host, nil, &hints, &list) == 0, let first = list else { return .lost }
            defer { freeaddrinfo(list) }
            let descriptor = socket(AF_INET, SOCK_DGRAM, IPPROTO_ICMP)
            guard descriptor >= 0 else { return .unknown }
            defer { close(descriptor) }
            var limit = timeval(tv_sec: 3, tv_usec: 0)
            setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
            if let name = Interface.shared.name {
                var index = if_nametoindex(name)
                setsockopt(descriptor, IPPROTO_IP, IP_BOUND_IF, &index, socklen_t(MemoryLayout<UInt32>.size))
            }
            let mark = UInt16.random(in: 1...UInt16.max)
            var packet: [UInt8] = [8, 0, 0, 0, 0x4E, 0x59, UInt8(mark >> 8), UInt8(mark & 255)] + [UInt8](repeating: 7, count: 24)
            var sum = stride(from: 0, to: packet.count, by: 2).reduce(UInt32(0)) { $0 + UInt32(packet[$1]) << 8 + UInt32(packet[$1 + 1]) }
            while sum >> 16 != 0 { sum = sum & 0xFFFF + sum >> 16 }
            let check = ~UInt16(truncatingIfNeeded: sum)
            packet[2] = UInt8(check >> 8)
            packet[3] = UInt8(check & 255)
            let begin = DispatchTime.now().uptimeNanoseconds
            guard sendto(descriptor, packet, packet.count, 0, first.pointee.ai_addr, first.pointee.ai_addrlen) == packet.count else { return .lost }
            var answer = [UInt8](repeating: 0, count: 256)
            while DispatchTime.now().uptimeNanoseconds - begin < 3_000_000_000 {
                let count = recv(descriptor, &answer, answer.count, 0)
                guard count > 0 else { return .lost }
                let start = answer[0] >> 4 == 4 ? Int(answer[0] & 15) * 4 : 0
                guard count >= start + 8, answer[start] == 0, answer[start + 6] == UInt8(mark >> 8), answer[start + 7] == UInt8(mark & 255) else { continue }
                return .value(max(1, Int((DispatchTime.now().uptimeNanoseconds - begin) / 1_000_000)))
            }
            return .lost
        }
    }
}

final class Interface {
    static let shared = Interface()
    private let monitor = NWPathMonitor()

    private init() { monitor.start(queue: DispatchQueue(label: "nyrok.interface")) }

    var name: String? {
        let path = monitor.currentPath
        guard path.usesInterfaceType(.other) else { return nil }
        return path.availableInterfaces.first { $0.type != .other && $0.type != .loopback }?.name
    }
}
