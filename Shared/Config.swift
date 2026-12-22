import Foundation

enum Mode: String, CaseIterable, Codable {
    case all
    case russiaDirect
}

enum Resolver: String, CaseIterable, Codable {
    case cloudflare
    case google
    case adguard

    var address: String {
        switch self {
        case .cloudflare: return "1.1.1.1"
        case .google: return "8.8.8.8"
        case .adguard: return "94.140.14.14"
        }
    }
}

typealias JSON = [String: Any]

enum Config {
    static let proxyTag = "proxy"
    static let russianResolver = "77.88.8.8"
    static let russianDomains = ["geosite:category-ru", "domain:ru", "domain:su", "domain:xn--p1ai"]
    static let mtu = 1500

    static func build(server: Server, mode: Mode, resolver: Resolver) throws -> String {
        let proxies = try server.outbounds()
        let doh = "https://\(resolver.address)/dns-query"
        var servers: [Any] = [doh]
        var rules: [JSON] = []
        if mode == .russiaDirect {
            servers.insert(["address": russianResolver, "domains": russianDomains, "skipFallback": true] as JSON, at: 0)
            rules.append(["inboundTag": ["dns-in"], "ip": [russianResolver], "outboundTag": "direct"])
        }
        rules.append(["inboundTag": ["dns-in"], "outboundTag": proxyTag])
        rules.append(["inboundTag": ["tun"], "port": "53", "outboundTag": "dns-out"])
        if mode == .russiaDirect {
            rules.append(["domain": russianDomains, "outboundTag": "direct"])
            rules.append(["ip": ["geoip:ru", "geoip:private"], "outboundTag": "direct"])
        } else {
            rules.append(["ip": ["geoip:private"], "outboundTag": "direct"])
        }
        rules.append(["network": "tcp,udp", "outboundTag": proxyTag])
        let config: JSON = [
            "log": ["loglevel": "warning"],
            "dns": ["servers": servers, "queryStrategy": "UseIPv4", "tag": "dns-in"] as JSON,
            "policy": ["levels": ["0": ["connIdle": 120, "bufferSize": 32]]],
            "inbounds": [[
                "tag": "tun",
                "protocol": "tun",
                "settings": ["name": "utun", "mtu": mtu] as JSON,
                "sniffing": ["enabled": true, "destOverride": ["http", "tls", "quic"]] as JSON
            ] as JSON],
            "outbounds": proxies + [
                ["tag": "direct", "protocol": "freedom"],
                ["tag": "dns-out", "protocol": "dns", "settings": ["rules": [
                    ["action": "hijack", "qType": "1,28"],
                    ["action": "return", "rCode": 0] as JSON
                ]]]
            ],
            "routing": ["domainStrategy": mode == .russiaDirect ? "IPIfNonMatch" : "AsIs", "rules": rules] as JSON
        ]
        return try text(config)
    }

    static func text(_ value: Any, pretty: Bool = false) throws -> String {
        let options: JSONSerialization.WritingOptions = pretty ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes] : [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try JSONSerialization.data(withJSONObject: value, options: options), as: UTF8.self)
    }

    static func mapAddresses(_ config: String, _ transform: (String) throws -> String) throws -> String {
        guard var root = try JSONSerialization.jsonObject(with: Data(config.utf8)) as? JSON,
              let outbounds = root["outbounds"] as? [JSON] else { return config }
        root["outbounds"] = try outbounds.map { outbound -> JSON in
            guard var settings = outbound["settings"] as? JSON else { return outbound }
            if let address = settings["address"] as? String {
                settings["address"] = try transform(address)
            }
            for key in ["vnext", "servers"] {
                guard let list = settings[key] as? [JSON] else { continue }
                settings[key] = try list.map { item -> JSON in
                    guard let address = item["address"] as? String else { return item }
                    var item = item
                    item["address"] = try transform(address)
                    return item
                }
            }
            var outbound = outbound
            outbound["settings"] = settings
            return outbound
        }
        return try text(root)
    }
}
