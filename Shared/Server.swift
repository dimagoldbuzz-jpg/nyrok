import Foundation

enum LinkError: LocalizedError {
    case unsupported(String)
    case broken
    case open(String)

    var errorDescription: String? {
        switch self {
        case .unsupported(let what): return "Не поддерживается: \(what)"
        case .broken: return "Ссылка повреждена"
        case .open(let what): return "\(what) без шифрования не поддерживается, Xray такое запретил"
        }
    }
}

struct Server: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var raw: String
    var kind: String
    var host: String
    var port: Int
    var usesUDP: Bool
    var country: String?
    var city: String?

    var isJSON: Bool { raw.hasPrefix("{") }

    func outbounds() throws -> [JSON] {
        isJSON ? try JSONServer.outbounds(raw) : [try ServerLink(raw).outbound()]
    }

    func json() throws -> String {
        isJSON ? raw : try Config.text(["outbounds": try outbounds()], pretty: true)
    }
}

enum Import {
    static func servers(from text: String) -> [Server] {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
        if clean.hasPrefix("{") || clean.hasPrefix("[") { return JSONServer.parse(clean) }
        if let decoded = Base64.text(clean), decoded.contains("://") { return servers(from: decoded) }
        if let decoded = Base64.text(clean), decoded.hasPrefix("{") || decoded.hasPrefix("[") { return JSONServer.parse(decoded) }
        return clean.components(separatedBy: .newlines).compactMap { line in
            try? ServerLink(line.trimmingCharacters(in: .whitespaces)).server()
        }
    }
}

enum Base64 {
    static func text(_ value: String) -> String? {
        guard let data = data(value) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func data(_ value: String) -> Data? {
        var clean = value.components(separatedBy: .whitespacesAndNewlines).joined()
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while clean.hasSuffix("=") { clean.removeLast() }
        clean += String(repeating: "=", count: (4 - clean.count % 4) % 4)
        return Data(base64Encoded: clean)
    }
}

enum JSONServer {
    static let service: Set<String> = ["freedom", "blackhole", "dns", "loopback", "drop"]

    static func parse(_ text: String) -> [Server] {
        guard let value = try? JSONSerialization.jsonObject(with: Data(text.utf8)) else { return [] }
        let items = value as? [JSON] ?? (value as? JSON).map { [$0] } ?? []
        return items.compactMap { item in
            let whole = item["outbounds"] == nil ? ["outbounds": [item]] : item
            guard let raw = try? Config.text(whole, pretty: true),
                  let main = mainOutbound(whole),
                  let kind = main["protocol"] as? String,
                  let end = endpoint(main) else { return nil }
            let stream = main["streamSettings"] as? JSON
            let network = (stream?["network"] ?? stream?["method"]) as? String
            let name = (item["remarks"] ?? item["ps"]) as? String ?? main["tag"] as? String ?? end.host
            return Server(id: raw, name: name, raw: raw, kind: kind, host: end.host, port: end.port,
                          usesUDP: kind == "hysteria" || network == "hysteria" || network == "kcp" || kind == "wireguard")
        }
    }

    static func mainOutbound(_ config: JSON) -> JSON? {
        let all = (config["outbounds"] as? [JSON] ?? []).filter { !service.contains($0["protocol"] as? String ?? "freedom") }
        return all.first { $0["tag"] as? String == Config.proxyTag } ?? all.first
    }

    static func endpoint(_ outbound: JSON) -> (host: String, port: Int)? {
        guard let settings = outbound["settings"] as? JSON else { return nil }
        let nested = (settings["vnext"] as? [JSON])?.first ?? (settings["servers"] as? [JSON])?.first
        let source = nested ?? settings
        guard let host = source["address"] as? String, let port = (source["port"] as? NSNumber)?.intValue else { return nil }
        return (host, port)
    }

    static func outbounds(_ raw: String) throws -> [JSON] {
        guard let config = try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? JSON,
              var main = mainOutbound(config), let end = endpoint(main) else { throw LinkError.broken }
        let mainTag = main["tag"] as? String
        main["tag"] = Config.proxyTag
        if let stream = main["streamSettings"] as? JSON { main["streamSettings"] = named(stream, host: end.host) }
        let reserved: Set<String> = [Config.proxyTag, "direct", "block", "dns-out"]
        let rest = (config["outbounds"] as? [JSON] ?? []).filter {
            guard let tag = $0["tag"] as? String, let kind = $0["protocol"] as? String else { return false }
            return tag != mainTag && !reserved.contains(tag) && kind != "dns"
        }
        return [main] + rest
    }

    static func named(_ stream: JSON, host: String) -> JSON {
        var stream = stream
        guard !Address.isIP(host) else { return stream }
        if stream["security"] as? String == "tls" {
            var tls = stream["tlsSettings"] as? JSON ?? [:]
            if (tls["serverName"] as? String ?? "").isEmpty { tls["serverName"] = host }
            stream["tlsSettings"] = tls
        }
        for key in ["wsSettings", "xhttpSettings", "splithttpSettings", "httpupgradeSettings"] {
            guard var settings = stream[key] as? JSON else { continue }
            let header = (settings["headers"] as? JSON)?["Host"] as? String ?? ""
            if (settings["host"] as? String ?? "").isEmpty && header.isEmpty {
                let tls = (stream["tlsSettings"] as? JSON)?["serverName"] as? String
                let reality = (stream["realitySettings"] as? JSON)?["serverName"] as? String
                settings["host"] = tls ?? reality ?? host
            }
            stream[key] = settings
        }
        return stream
    }
}

enum Address {
    static func isPrivate(_ host: String) -> Bool {
        var v4 = in_addr()
        if inet_pton(AF_INET, host, &v4) == 1 {
            let value = UInt32(bigEndian: v4.s_addr)
            return value >> 24 == 10 || value >> 24 == 127 || value >> 20 == 0xAC1 || value >> 16 == 0xC0A8 || value >> 16 == 0xA9FE
        }
        let name = host.lowercased()
        if name.contains(":") { return name == "::1" || name.hasPrefix("fc") || name.hasPrefix("fd") || name.hasPrefix("fe80") }
        return name == "localhost" || [".local", ".lan", ".internal", ".home.arpa"].contains { name.hasSuffix($0) }
    }

    static func isIP(_ host: String) -> Bool {
        var v4 = in_addr()
        var v6 = in6_addr()
        return inet_pton(AF_INET, host, &v4) == 1 || inet_pton(AF_INET6, host, &v6) == 1
    }
}
