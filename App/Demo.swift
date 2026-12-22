#if DEBUG
import Foundation

enum Demo {
    private static let environment = ProcessInfo.processInfo.environment
    static let isFresh = environment["NYROK_FRESH"] != nil
    static let isOn = environment["NYROK_DEMO"] != nil
    static let isConnected = environment["NYROK_DEMO"] == "on"
    static let screen = environment["NYROK_SCREEN"] ?? ""
    static let target = environment["NYROK_TARGET"] ?? "DE"

    private static let names = ["🇩🇪 Германия, Франкфурт", "🇳🇱 Нидерланды, Амстердам", "🇫🇮 Финляндия, Хельсинки", "🇺🇸 США, Нью-Йорк", "🇯🇵 Япония, Токио", "🇹🇷 Турция, Стамбул"]

    static let subscriptions: [Subscription] = {
        var main = Subscription(title: "Demo Plus", url: URL(string: "https://example.com/sub"))
        main.servers = names.enumerated().map { index, name in
            Loader.located(Server(id: "\(index)", name: name, raw: "vless://demo@example.com:443", kind: "vless", host: "example.com", port: 443, usesUDP: false))
        }
        main.used = 42_300_000_000
        main.total = 107_374_182_400
        main.expires = Date(timeIntervalSince1970: 1_805_000_000)
        main.updated = Date()
        main.support = URL(string: "https://example.com/help")
        main.announce = "Добавили сервер в Токио"
        var own = Subscription(title: Store.ownTitle)
        own.servers = [Loader.located(Server(id: "own", name: "Домашний", raw: "vless://demo@example.com:443", kind: "vless", host: "example.com", port: 443, usesUDP: false))]
        return [main, own]
    }()

    static let selected = subscriptions[0].servers.first { $0.country == target }?.id
    static let pings: [String: Ping] = ["0": .value(48), "1": .value(56), "2": .value(39), "3": .value(168), "4": .value(312), "5": .lost, "own": .unknown]
}
#endif
