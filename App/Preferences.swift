import Foundation

enum Key {
    static let appearance = "appearance"
    static let mode = "mode"
    static let resolver = "resolver"
    static let onDemand = "onDemand"
    static let interval = "interval"
    static let sendsDevice = "sendsDevice"
    static let device = "device"
    static let agent = "agent"
    static let ping = "ping"
    static let order = "order"
    static let start = "start"
    static let rules = "rules"
    static let usesProviderRules = "usesProviderRules"
    static let fragments = "fragments"
    static let packets = "packets"
    static let length = "length"
    static let delay = "delay"
    static let mux = "mux"
    static let mtu = "mtu"
    static let everything = "everything"
    static let hidesLocal = "hidesLocal"
    static let hidesPush = "hidesPush"
    static let reminds = "reminds"
}

enum PingKind: String, CaseIterable {
    case proxy
    case tcp
    case icmp

    var title: String {
        switch self {
        case .proxy: return "Через сервер"
        case .tcp: return "TCP"
        case .icmp: return "ICMP"
        }
    }

    static var current: PingKind { UserDefaults.standard.string(forKey: Key.ping).flatMap(PingKind.init) ?? .proxy }
}

enum Order: String, CaseIterable {
    case provider
    case ping
    case name

    var title: String {
        switch self {
        case .provider: return "Как в подписке"
        case .ping: return "По пингу"
        case .name: return "По названию"
        }
    }
}

enum Start: String, CaseIterable {
    case none
    case last
    case fastest
    case random

    var title: String {
        switch self {
        case .none: return "Не подключать"
        case .last: return "Последний"
        case .fastest: return "Самый быстрый"
        case .random: return "Случайный"
        }
    }
}

enum Preferences {
    private static var defaults: UserDefaults { .standard }

    static var rules: Rules {
        get { defaults.data(forKey: Key.rules).flatMap { try? JSONDecoder().decode(Rules.self, from: $0) } ?? Rules() }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: Key.rules) }
    }

    static var agent: String {
        let own = defaults.string(forKey: Key.agent)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return own.isEmpty ? "Nyrok/\(About.version)" : own
    }

    static func options(provider: Rules?) -> Options {
        let usesProvider = defaults.object(forKey: Key.usesProviderRules) as? Bool ?? true
        let mtu = defaults.integer(forKey: Key.mtu)
        return Options(
            mode: defaults.string(forKey: Key.mode).flatMap(Mode.init) ?? .all,
            resolver: defaults.string(forKey: Key.resolver).flatMap(Resolver.init) ?? .cloudflare,
            rules: rules.joined(with: usesProvider ? provider : nil),
            fragment: defaults.bool(forKey: Key.fragments) ? Fragment(
                packets: defaults.string(forKey: Key.packets) ?? "",
                length: defaults.string(forKey: Key.length) ?? "",
                delay: defaults.string(forKey: Key.delay) ?? "") : nil,
            mux: defaults.bool(forKey: Key.mux),
            mtu: (1280...1500).contains(mtu) ? mtu : Config.mtu
        )
    }
}

enum About {
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    static let engine = "26.11.9"
    static let source = URL(string: "https://github.com/dimagoldbuzz-jpg/nyrok")
    static let channel: URL? = nil
    static let contact: URL? = nil
}
