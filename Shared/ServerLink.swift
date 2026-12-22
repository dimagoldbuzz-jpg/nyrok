import Foundation

struct ServerLink {
    let raw: String
    let scheme: String
    var name: String
    var user: String
    var host: String
    var port: Int
    var query: [String: String]

    init(_ raw: String) throws {
        guard let mark = raw.range(of: "://") else { throw LinkError.broken }
        self.raw = raw
        scheme = raw[..<mark.lowerBound].lowercased()
        var rest = String(raw[mark.upperBound...])
        name = ""
        user = ""
        host = ""
        port = 0
        query = [:]
        if let hash = rest.firstIndex(of: "#") {
            let tail = String(rest[rest.index(after: hash)...])
            name = tail.removingPercentEncoding ?? tail
            rest = String(rest[..<hash])
        }
        if scheme == "vmess" {
            try readVMess(rest)
            return
        }
        if let mark = rest.firstIndex(of: "?") {
            for pair in rest[rest.index(after: mark)...].split(separator: "&") {
                let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
                let value = parts.count > 1 ? parts[1] : ""
                query[parts[0]] = value.removingPercentEncoding ?? value
            }
            rest = String(rest[..<mark])
        }
        if scheme == "ss", !rest.contains("@"), let decoded = Base64.text(rest) { rest = decoded }
        guard let at = rest.lastIndex(of: "@") else { throw LinkError.broken }
        let owner = String(rest[..<at])
        user = owner.removingPercentEncoding ?? owner
        try readAddress(String(rest[rest.index(after: at)...]))
    }

    private mutating func readAddress(_ value: String) throws {
        var value = value
        if let slash = value.firstIndex(of: "/") { value = String(value[..<slash]) }
        guard let colon = value.lastIndex(of: ":") else { throw LinkError.broken }
        let digits = value[value.index(after: colon)...].prefix { $0.isNumber }
        host = String(value[..<colon]).trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        port = Int(digits) ?? 0
        guard !host.isEmpty, (1...65535).contains(port) else { throw LinkError.broken }
    }

    private mutating func readVMess(_ body: String) throws {
        guard let data = Base64.data(body), let value = try? JSONSerialization.jsonObject(with: data) as? JSON else { throw LinkError.broken }
        func text(_ key: String) -> String { value[key].map { "\($0)" } ?? "" }
        if name.isEmpty { name = text("ps") }
        user = text("id")
        host = text("add")
        port = Int(text("port")) ?? 0
        query = ["type": text("net"), "headerType": text("type"), "host": text("host"), "path": text("path"),
                 "security": text("tls"), "sni": text("sni"), "alpn": text("alpn"), "fp": text("fp"), "scy": text("scy"),
                 "serviceName": text("path"), "mode": text("type")]
        guard !user.isEmpty, !host.isEmpty, (1...65535).contains(port) else { throw LinkError.broken }
    }

    private func value(_ keys: String...) -> String? {
        keys.lazy.compactMap { query[$0] }.first { !$0.isEmpty }
    }

    func server() throws -> Server {
        _ = try outbound()
        let base = raw.split(separator: "#", maxSplits: 1).first.map(String.init) ?? raw
        return Server(id: base, name: name.isEmpty ? host : name, raw: raw, kind: kind, host: host, port: port, usesUDP: kind == "hysteria2")
    }

    private var kind: String {
        switch scheme {
        case "ss": return "shadowsocks"
        case "hy2": return "hysteria2"
        case "socks5": return "socks"
        default: return scheme
        }
    }

    func outbound() throws -> JSON {
        var settings: JSON = ["address": host, "port": port]
        var name = kind
        var stream: JSON?
        switch kind {
        case "vless":
            settings["id"] = user
            settings["encryption"] = value("encryption") ?? "none"
            if let flow = value("flow") { settings["flow"] = flow }
            stream = try transport()
            if value("encryption") ?? "none" == "none" { try requireSecurity(stream, "VLESS") }
        case "vmess":
            settings["id"] = user
            settings["security"] = value("scy") ?? "auto"
            stream = try transport()
        case "trojan":
            settings["password"] = user
            stream = try transport(security: "tls")
            try requireSecurity(stream, "Trojan")
        case "shadowsocks":
            if value("plugin") != nil { throw LinkError.unsupported("плагин Shadowsocks") }
            let secret = user.contains(":") ? user : Base64.text(user) ?? ""
            let parts = secret.split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { throw LinkError.broken }
            settings["method"] = parts[0]
            settings["password"] = parts[1]
        case "socks":
            let secret = user.contains(":") ? user : Base64.text(user) ?? user
            let parts = secret.split(separator: ":", maxSplits: 1).map(String.init)
            if parts.count == 2 {
                settings["user"] = parts[0]
                settings["pass"] = parts[1]
            }
        case "hysteria2":
            name = "hysteria"
            settings["version"] = 2
            stream = hysteria()
        default:
            throw LinkError.unsupported(scheme)
        }
        var result: JSON = ["tag": Config.proxyTag, "protocol": name, "settings": settings]
        if let stream { result["streamSettings"] = JSONServer.named(stream, host: host) }
        return result
    }

    private func requireSecurity(_ stream: JSON?, _ what: String) throws {
        if stream?["security"] as? String == "none", !Address.isPrivate(host) { throw LinkError.open(what) }
    }

    private func tls() -> JSON {
        var tls: JSON = [:]
        if let sni = value("sni", "peer") { tls["serverName"] = sni }
        if let fp = value("fp") { tls["fingerprint"] = fp }
        if let alpn = value("alpn") { tls["alpn"] = alpn.split(separator: ",").map(String.init) }
        if let pin = value("pcs", "pinSHA256") { tls["pinnedPeerCertSha256"] = pin.replacingOccurrences(of: ":", with: "").lowercased() }
        if let names = value("vcn") { tls["verifyPeerCertByName"] = names }
        if let ech = value("ech") { tls["echConfigList"] = ech }
        return tls
    }

    private func hysteria() -> JSON {
        var tls = tls()
        tls["alpn"] = ["h3"]
        var stream: JSON = ["network": "hysteria", "security": "tls", "tlsSettings": tls,
                            "hysteriaSettings": ["version": 2, "auth": user] as JSON]
        if value("obfs") == "salamander", let password = value("obfs-password") {
            stream["finalmask"] = ["udp": [["type": "salamander", "settings": ["password": password]] as JSON]]
        }
        return stream
    }

    private func transport(security fallback: String = "none") throws -> JSON {
        var stream: JSON = [:]
        let asked = value("security")?.lowercased() ?? fallback
        let security = asked == "false" ? "none" : asked
        switch security {
        case "none":
            stream["security"] = "none"
        case "tls":
            stream["security"] = "tls"
            stream["tlsSettings"] = tls()
        case "reality":
            var reality: JSON = ["fingerprint": value("fp") ?? "chrome", "serverName": value("sni") ?? "",
                                 "publicKey": value("pbk") ?? "", "shortId": value("sid") ?? "", "spiderX": value("spx") ?? ""]
            if let verify = value("pqv") { reality["mldsa65Verify"] = verify }
            stream["security"] = "reality"
            stream["realitySettings"] = reality
        default:
            throw LinkError.unsupported(security)
        }
        let network = value("type")?.lowercased() ?? "tcp"
        let path = value("path") ?? "/"
        var web: JSON = ["path": path]
        if let host = value("host") { web["host"] = host }
        switch network {
        case "tcp", "raw":
            stream["network"] = "raw"
            if value("headerType") == "http" {
                var request: JSON = ["path": path.split(separator: ",").map(String.init)]
                if let host = value("host") { request["headers"] = ["Host": host.split(separator: ",").map(String.init)] }
                stream["rawSettings"] = ["header": ["type": "http", "request": request] as JSON]
            }
        case "ws":
            stream["network"] = "ws"
            stream["wsSettings"] = web
        case "httpupgrade":
            stream["network"] = "httpupgrade"
            stream["httpupgradeSettings"] = web
        case "grpc":
            stream["network"] = "grpc"
            var grpc: JSON = ["serviceName": value("serviceName") ?? "", "multiMode": value("mode") == "multi"]
            if let authority = value("authority") { grpc["authority"] = authority }
            stream["grpcSettings"] = grpc
        case "xhttp", "splithttp":
            stream["network"] = "xhttp"
            if scheme != "vmess", let mode = value("mode") { web["mode"] = mode }
            if let extra = value("extra"), let parsed = try? JSONSerialization.jsonObject(with: Data(extra.utf8)) { web["extra"] = parsed }
            stream["xhttpSettings"] = web
        default:
            throw LinkError.unsupported(network)
        }
        return stream
    }
}
