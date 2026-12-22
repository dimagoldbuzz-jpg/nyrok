import Foundation

struct Subscription: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var url: URL?
    var servers: [Server] = []
    var hidden: Set<String> = []
    var used: Int64?
    var total: Int64?
    var expires: Date?
    var support: URL?
    var updated: Date?
    var page: URL?
    var announce: String?
    var announceLink: URL?
    var every: Int?
    var rules: Rules?
    var spare: URL?
    var isCollapsed: Bool?
    var isPinned: Bool?

    private static let endless: Int64 = 1 << 50

    var visible: [Server] { hidden.isEmpty ? servers : servers.filter { !hidden.contains($0.id) } }
    var isExpired: Bool { expires.map { $0 < Date() } ?? false }
    var day: String? { expires?.formatted(.dateTime.day().month(.wide).year().locale(Locale(identifier: "ru"))) }
    var daysLeft: Int? { expires.flatMap { Calendar.current.dateComponents([.day], from: Date(), to: $0).day } }
    var limit: Int64? { total.flatMap { $0 > 0 && $0 < Subscription.endless ? $0 : nil } }
    var part: Double? { limit.map { min(1, max(0, Double(used ?? 0) / Double($0))) } }
    var hasPlan: Bool { used != nil || limit != nil || expires != nil }

    static func size(_ bytes: Int64) -> String {
        let steps: [(Double, String)] = [(1_099_511_627_776, "ТБ"), (1_073_741_824, "ГБ"), (1_048_576, "МБ")]
        let step = steps.first { Double(bytes) >= $0.0 } ?? steps[2]
        let value = Double(max(0, bytes)) / step.0
        return value.formatted(.number.precision(.fractionLength(0...(value < 10 ? 1 : 0))).locale(Locale(identifier: "ru"))) + " " + step.1
    }

    static func days(_ count: Int) -> String {
        let tail = count % 100
        let word = (11...14).contains(tail) ? "дней" : count % 10 == 1 ? "день" : (2...4).contains(count % 10) ? "дня" : "дней"
        return "\(count) \(word)"
    }
}

enum StoreError: LocalizedError {
    case nothing
    case answer(Int)
    case empty
    case device
    case limit
    case encrypted
    case badRules

    var errorDescription: String? {
        switch self {
        case .nothing: return "Здесь нет ссылки на сервер или подписку"
        case .answer(let code): return "Провайдер ответил ошибкой \(code)"
        case .empty: return "В подписке нет серверов, которые можно открыть"
        case .device: return "Провайдер просит ID устройства. Включи его в настройках"
        case .limit: return "Лимит устройств исчерпан. Удали лишнее устройство у провайдера"
        case .encrypted: return "Эта ссылка зашифрована для Happ. Попроси у провайдера обычную"
        case .badRules: return "Правила в ссылке повреждены"
        }
    }
}

enum Inlet {
    case text(String)
    case rules(Rules)

    private static let apps: Set<String> = ["nyrok", "happ", "v2raytun", "hiddify", "streisand", "v2box", "sub"]

    static func read(_ text: String) throws -> Inlet {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let mark = clean.range(of: "://"), apps.contains(clean[..<mark.lowerBound].lowercased()) else { return .text(clean) }
        var rest = String(clean[mark.upperBound...])
        let lower = rest.lowercased()
        if lower.hasPrefix("crypt") { throw StoreError.encrypted }
        if lower.hasPrefix("routing/off") { return .rules(Rules()) }
        if lower.hasPrefix("routing/") {
            guard let rules = Rules(link: clean) else { throw StoreError.badRules }
            return .rules(rules)
        }
        if lower.hasPrefix("install"), let query = rest.range(of: "url=") {
            rest = String(rest[query.upperBound...].prefix { $0 != "&" })
        } else {
            for word in ["add/", "import/", "install-config/", "install-sub/"] where lower.hasPrefix(word) {
                rest = String(rest.dropFirst(word.count))
                break
            }
        }
        if !rest.contains("://") { rest = rest.removingPercentEncoding ?? rest }
        if !rest.contains("://"), let decoded = Base64.text(rest) { rest = decoded }
        guard rest.contains("://") else { throw StoreError.nothing }
        return .text(rest)
    }
}

enum Loader {
    static func located(_ server: Server) -> Server {
        var server = server
        let place = Places.shared.locate(server.name)
        server.country = place.country
        server.city = place.city
        return server
    }

    static func load(_ subscription: Subscription) async throws -> Subscription {
        guard let url = subscription.url else { return subscription }
        do {
            return try await load(subscription, from: url)
        } catch {
            guard let spare = subscription.spare, spare != url, !(error is CancellationError) else { throw error }
            return try await load(subscription, from: spare)
        }
    }

    private static func load(_ subscription: Subscription, from url: URL) async throws -> Subscription {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue(Preferences.agent, forHTTPHeaderField: "User-Agent")
        if UserDefaults.standard.bool(forKey: Key.sendsDevice) {
            let version = ProcessInfo.processInfo.operatingSystemVersion
            request.setValue(deviceID, forHTTPHeaderField: "x-hwid")
            request.setValue("iOS", forHTTPHeaderField: "x-device-os")
            request.setValue("\(version.majorVersion).\(version.minorVersion)", forHTTPHeaderField: "x-ver-os")
            request.setValue("iPhone", forHTTPHeaderField: "x-device-model")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let http = response as? HTTPURLResponse
        func isOn(_ name: String) -> Bool { ["true", "1"].contains(http?.value(forHTTPHeaderField: name)?.lowercased() ?? "") }
        if isOn("x-hwid-not-supported") { throw StoreError.device }
        if isOn("x-hwid-max-devices-reached") || isOn("x-hwid-limit") { throw StoreError.limit }
        if let code = http?.statusCode, !(200..<300).contains(code) { throw StoreError.answer(code) }
        return try parse(String(decoding: data, as: UTF8.self), header: { http?.value(forHTTPHeaderField: $0) }, into: subscription)
    }

    static func parse(_ body: String, header: (String) -> String?, into old: Subscription) throws -> Subscription {
        let found = Import.servers(from: body)
        guard !found.isEmpty else { throw StoreError.empty }
        let plain = body.contains("://") ? body : Base64.text(body) ?? body
        var inline: [String: String] = [:]
        for line in plain.split(whereSeparator: \.isNewline) where line.hasPrefix("#") {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[line.index(after: line.startIndex)..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            guard name.count < 40, !name.contains(" "), inline[name] == nil else { continue }
            inline[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        func field(_ name: String) -> String? { [header(name), inline[name]].compactMap { $0 }.first { !$0.isEmpty } }
        func words(_ name: String, _ limit: Int) -> String? {
            guard let text = field(name) else { return nil }
            let ready = text.hasPrefix("base64:") ? Base64.text(String(text.dropFirst(7))) ?? "" : text.removingPercentEncoding ?? text
            let clean = String(ready.trimmingCharacters(in: .whitespacesAndNewlines).prefix(limit))
            return clean.isEmpty ? nil : clean
        }
        func link(_ name: String) -> URL? {
            field(name).flatMap { URL(string: $0) }.flatMap { ["http", "https", "tg"].contains($0.scheme?.lowercased() ?? "") ? $0 : nil }
        }
        var result = old
        var seen = Set<String>()
        result.servers = found.filter { seen.insert($0.id).inserted }.map(located)
        result.hidden = old.hidden.intersection(seen)
        result.updated = Date()
        result.title = words("profile-title", 60) ?? old.title
        result.support = link("support-url")
        result.page = link("profile-web-page-url")
        result.announce = words("announce", 200)
        result.announceLink = link("announce-url")
        result.every = field("profile-update-interval").flatMap { Double($0) }.flatMap { $0 >= 1 && $0 < 10_000 ? Int($0) : nil }
        result.rules = field("routing").flatMap(Rules.init(link:))
        result.spare = link("fallback-url")
        if let fresh = link("new-url"), fresh.scheme?.hasPrefix("http") == true { result.url = fresh }
        var info: [String: Int64] = [:]
        for pair in (field("subscription-userinfo") ?? "").split(separator: ";") {
            let parts = pair.split(separator: "=").map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, let number = Double(parts[1]), number.isFinite, abs(number) < 9e18 { info[parts[0].lowercased()] = Int64(number) }
        }
        result.used = info["download"].map { $0 + (info["upload"] ?? 0) }
        result.total = info["total"].flatMap { $0 > 0 ? $0 : nil }
        result.expires = info["expire"].flatMap { $0 > 0 ? Date(timeIntervalSince1970: TimeInterval($0)) : nil }
        return result
    }

    private static var deviceID: String {
        if let known = UserDefaults.standard.string(forKey: Key.device) { return known }
        let fresh = UUID().uuidString
        UserDefaults.standard.set(fresh, forKey: Key.device)
        return fresh
    }
}
