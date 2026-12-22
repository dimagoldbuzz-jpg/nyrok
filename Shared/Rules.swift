import Foundation

struct Rules: Codable, Equatable {
    var direct: [String] = []
    var proxy: [String] = []
    var block: [String] = []
    var isGlobal = true

    static let knownSites: Set<String> = ["category-ru"]
    static let knownAddresses: Set<String> = ["ru", "private"]

    var isEmpty: Bool { direct.isEmpty && proxy.isEmpty && block.isEmpty && isGlobal }

    init() {}

    init(direct: String, proxy: String, block: String) {
        self.direct = Rules.lines(direct)
        self.proxy = Rules.lines(proxy)
        self.block = Rules.lines(block)
    }

    init?(link: String) {
        guard let mark = link.range(of: "://routing/") else { return nil }
        let parts = link[mark.upperBound...].split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2, ["add", "onadd"].contains(parts[0]),
              let data = Base64.data(parts[1].removingPercentEncoding ?? parts[1]),
              let found = try? JSONSerialization.jsonObject(with: data) as? JSON else { return nil }
        let profile = Dictionary(found.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { first, _ in first })
        func list(_ keys: String...) -> [String] { keys.flatMap { profile[$0] as? [String] ?? [] } }
        direct = list("directsites", "directip")
        proxy = list("proxysites", "proxyip")
        block = list("blocksites", "blockip")
        isGlobal = "\(profile["globalproxy"] ?? "true")".lowercased() != "false"
    }

    static func lines(_ text: String) -> [String] {
        text.components(separatedBy: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",;"))).filter { !$0.isEmpty }
    }

    func joined(with other: Rules?) -> Rules {
        guard let other else { return self }
        var result = self
        result.direct += other.direct
        result.proxy += other.proxy
        result.block += other.block
        result.isGlobal = isGlobal && other.isGlobal
        return result
    }

    func routing(proxyTag: String) -> [JSON] {
        [(block, "block"), (proxy, proxyTag), (direct, "direct")].flatMap { entries, tag -> [JSON] in
            let (sites, addresses) = Rules.split(entries)
            var found: [JSON] = []
            if !sites.isEmpty { found.append(["domain": sites, "outboundTag": tag]) }
            if !addresses.isEmpty { found.append(["ip": addresses, "outboundTag": tag]) }
            return found
        }
    }

    static func split(_ entries: [String]) -> (sites: [String], addresses: [String]) {
        var sites: [String] = []
        var addresses: [String] = []
        for entry in entries {
            let text = entry.trimmingCharacters(in: .whitespaces)
            if let address = address(text) {
                addresses.append(address)
            } else if let site = site(text) {
                sites.append(site)
            }
        }
        return (sites, addresses)
    }

    private static func address(_ text: String) -> String? {
        if text.lowercased().hasPrefix("geoip:") {
            return knownAddresses.contains(String(text.dropFirst(6)).lowercased()) ? text.lowercased() : nil
        }
        let parts = text.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard let host = parts.first, parts.count < 3, Address.isIP(host) else { return nil }
        guard parts.count == 2 else { return text }
        guard let size = Int(parts[1]), (0...(host.contains(":") ? 128 : 32)).contains(size) else { return nil }
        return text
    }

    private static func site(_ text: String) -> String? {
        let parts = text.split(separator: ":", maxSplits: 1).map(String.init)
        if parts.count == 2 {
            switch parts[0].lowercased() {
            case "geosite": return knownSites.contains(parts[1].lowercased()) ? text.lowercased() : nil
            case "domain", "full", "keyword": return "\(parts[0].lowercased()):\(parts[1].lowercased())"
            case "regexp": return (try? NSRegularExpression(pattern: parts[1])) == nil ? nil : text
            default: break
            }
        }
        var name = text.lowercased()
        if let mark = name.range(of: "://") { name = String(name[mark.upperBound...]) }
        name = String(name.prefix { $0 != "/" && $0 != ":" })
        if name.hasPrefix("*.") { name = String(name.dropFirst(2)) }
        guard name.contains("."), !name.contains("*"), !name.contains(" "), let ready = URL(string: "https://\(name)")?.host else { return nil }
        return "domain:\(ready)"
    }
}

struct Fragment: Equatable {
    var packets = "tlshello"
    var length = "100-200"
    var delay = "10-20"

    init(packets: String = "tlshello", length: String = "100-200", delay: String = "10-20") {
        self.packets = packets == "tlshello" || Fragment.isRange(packets) ? packets : "tlshello"
        self.length = Fragment.isRange(length) ? length : "100-200"
        self.delay = Fragment.isRange(delay) ? delay : "10-20"
    }

    static func isRange(_ text: String) -> Bool {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false).map { Int($0) }
        guard (1...2).contains(parts.count), let low = parts[0], let high = parts[parts.count - 1] else { return false }
        return low > 0 && low <= high && high < 10_000
    }
}

struct Options {
    var mode = Mode.all
    var resolver = Resolver.cloudflare
    var rules = Rules()
    var fragment: Fragment?
    var mux = false
    var mtu = Config.mtu
}
