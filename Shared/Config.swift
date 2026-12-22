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

    static func build(server: Server, options: Options) throws -> String {
        let mode = options.mode
        let resolver = options.resolver
        var proxies = try server.outbounds()
        proxies[0] = tuned(proxies[0], options)
        let own = options.rules.routing(proxyTag: proxyTag)
        let doh = "https://\(resolver.address)/dns-query"
        var servers: [Any] = [doh]
        var rules: [JSON] = []
        if mode == .russiaDirect {
            servers.insert(["address": russianResolver, "domains": russianDomains, "skipFallback": true] as JSON, at: 0)
            rules.append(["inboundTag": ["dns-in"], "ip": [russianResolver], "outboundTag": "direct"])
        }
        rules.append(["inboundTag": ["dns-in"], "outboundTag": proxyTag])
        rules.append(["inboundTag": ["tun"], "port": "53", "outboundTag": "dns-out"])
        rules += own
        if mode == .russiaDirect {
            rules.append(["domain": russianDomains, "outboundTag": "direct"])
            rules.append(["ip": ["geoip:ru", "geoip:private"], "outboundTag": "direct"])
        } else {
            rules.append(["ip": ["geoip:private"], "outboundTag": "direct"])
        }
        rules.append(["network": "tcp,udp", "outboundTag": options.rules.isGlobal ? proxyTag : "direct"])
        let config: JSON = [
            "log": ["loglevel": "warning"],
            "dns": ["servers": servers, "queryStrategy": "UseIPv4", "tag": "dns-in"] as JSON,
            "policy": ["levels": ["0": ["connIdle": 120, "bufferSize": 32]]],
            "inbounds": [[
                "tag": "tun",
                "protocol": "tun",
                "settings": ["name": "utun", "mtu": options.mtu] as JSON,
                "sniffing": ["enabled": true, "destOverride": ["http", "tls", "quic"]] as JSON
            ] as JSON],
            "outbounds": proxies + [
                ["tag": "direct", "protocol": "freedom"],
                ["tag": "block", "protocol": "blackhole"],
                ["tag": "dns-out", "protocol": "dns", "settings": ["rules": [
                    ["action": "hijack", "qType": "1,28"],
                    ["action": "return", "rCode": 0] as JSON
                ]]]
            ],
            "routing": ["domainStrategy": mode == .russiaDirect || own.contains { $0["ip"] != nil } ? "IPIfNonMatch" : "AsIs", "rules": rules] as JSON
        ]
        return try text(config)
    }

    static func probe(server: Server, interface: String?) throws -> String {
        var proxies = try server.outbounds()
        if let interface {
            proxies = proxies.map { outbound in
                var outbound = outbound
                var stream = outbound["streamSettings"] as? JSON ?? [:]
                var socket = stream["sockopt"] as? JSON ?? [:]
                guard socket["dialerProxy"] == nil else { return outbound }
                socket["interface"] = interface
                stream["sockopt"] = socket
                outbound["streamSettings"] = stream
                return outbound
            }
        }
        return try text(["log": ["loglevel": "none"], "outbounds": proxies] as JSON)
    }

    private static func tuned(_ outbound: JSON, _ options: Options) -> JSON {
        var outbound = outbound
        var stream = outbound["streamSettings"] as? JSON ?? [:]
        let network = stream["network"] as? String ?? "raw"
        let isSecure = ["tls", "reality"].contains(stream["security"] as? String ?? "none")
        if let fragment = options.fragment, isSecure, !["hysteria", "kcp", "mkcp"].contains(network) {
            var mask = stream["finalmask"] as? JSON ?? [:]
            if mask["tcp"] == nil {
                mask["tcp"] = [["type": "fragment", "settings": ["packets": fragment.packets, "length": fragment.length, "delay": fragment.delay]] as JSON]
                stream["finalmask"] = mask
                outbound["streamSettings"] = stream
            }
        }
        let flow = (outbound["settings"] as? JSON)?["flow"] as? String ?? ""
        let isMuxable = ["vless", "vmess", "trojan"].contains(outbound["protocol"] as? String ?? "") && ["raw", "tcp", "ws", "httpupgrade"].contains(network)
        if options.mux, isMuxable, flow.isEmpty, outbound["mux"] == nil {
            outbound["mux"] = ["enabled": true, "concurrency": 8] as JSON
        }
        return outbound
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
