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
    private var running = false

    func measure(_ servers: [Server]) async {
        #if DEBUG
        if Demo.isOn { results = Demo.pings; return }
        #endif
        guard !running else { return }
        running = true
        defer { running = false }
        for server in servers where results[server.id] == nil { results[server.id] = server.usesUDP ? .unknown : .measuring }
        await withTaskGroup(of: (String, Ping).self) { group in
            var queue = servers.filter { !$0.usesUDP }.makeIterator()
            func next() {
                guard let server = queue.next() else { return }
                group.addTask { (server.id, await Pinger.connect(server.host, server.port)) }
            }
            for _ in 0..<12 { next() }
            for await (id, ping) in group {
                results[id] = ping
                next()
            }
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
}
