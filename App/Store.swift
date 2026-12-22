import SwiftUI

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

    var visible: [Server] { servers.filter { !hidden.contains($0.id) } }
    var isExpired: Bool { expires.map { $0 < Date() } ?? false }
    var day: String? { expires?.formatted(.dateTime.day().month(.wide).year().locale(Locale(identifier: "ru"))) }
    var part: Double? { total.flatMap { $0 > 0 ? Double(used ?? 0) / Double($0) : nil } }
    var traffic: String? {
        guard let used else { return nil }
        guard let total, total > 0 else { return "\(Subscription.gigabytes(used)) ГБ, без лимита" }
        return "\(Subscription.gigabytes(used)) из \(Subscription.gigabytes(total)) ГБ"
    }

    private static func gigabytes(_ bytes: Int64) -> String {
        let value = Double(bytes) / 1_073_741_824
        return value.formatted(.number.precision(.fractionLength(0...(value < 10 ? 1 : 0))).locale(Locale(identifier: "ru")))
    }
}

enum StoreError: LocalizedError {
    case nothing
    case answer(Int)
    case empty
    case device

    var errorDescription: String? {
        switch self {
        case .nothing: return "Здесь нет ссылки на сервер или подписку"
        case .answer(let code): return "Провайдер ответил ошибкой \(code)"
        case .empty: return "В подписке нет серверов, которые можно открыть"
        case .device: return "Провайдер просит ID устройства. Включи его в настройках"
        }
    }
}

@MainActor
final class Store: ObservableObject {
    @Published private(set) var subscriptions: [Subscription] = []
    @Published private(set) var updating: Set<UUID> = []
    @Published private(set) var failures: [UUID: String] = [:]
    @Published var selectedID: String? { didSet { UserDefaults.standard.set(selectedID, forKey: "selected") } }

    private let file: URL
    static let ownTitle = "Мои серверы"

    init() {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        file = folder.appendingPathComponent("servers.json")
        selectedID = UserDefaults.standard.string(forKey: "selected")
        if let data = try? Data(contentsOf: file) { subscriptions = (try? JSONDecoder().decode([Subscription].self, from: data)) ?? [] }
        #if DEBUG
        if Demo.isOn { subscriptions = Demo.subscriptions; selectedID = Demo.selected }
        #endif
    }

    var servers: [Server] { subscriptions.flatMap(\.visible) }
    var current: Subscription? { subscriptions.first { $0.servers.contains { $0.id == selected?.id } } ?? subscriptions.first }
    var selected: Server? { servers.first { $0.id == selectedID } ?? servers.first }

    private func save() {
        guard let data = try? JSONEncoder().encode(subscriptions) else { return }
        try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func add(_ text: String) async throws {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !clean.contains(where: \.isWhitespace), let url = URL(string: clean), ["http", "https"].contains(url.scheme?.lowercased()), url.host != nil {
            if let known = subscriptions.first(where: { $0.url == url }) {
                try await refresh(known.id)
                return
            }
            let loaded = try await Loader.load(Subscription(title: url.host ?? "Подписка", url: url))
            subscriptions.append(loaded)
        } else {
            let found = Import.servers(from: clean).map(Loader.located)
            if found.isEmpty, clean.contains("://"), !clean.contains(where: \.isNewline) { _ = try ServerLink(clean).server() }
            guard !found.isEmpty else { throw StoreError.nothing }
            var own = subscriptions.first { $0.url == nil } ?? Subscription(title: Store.ownTitle)
            let fresh = found.filter { server in !own.servers.contains { $0.id == server.id } }
            own.servers += fresh
            own.hidden.subtract(found.map(\.id))
            if let index = subscriptions.firstIndex(where: { $0.id == own.id }) { subscriptions[index] = own } else { subscriptions.append(own) }
        }
        save()
    }

    func refresh(_ id: UUID) async throws {
        guard let current = subscriptions.first(where: { $0.id == id }), current.url != nil, !updating.contains(id) else { return }
        updating.insert(id)
        defer { updating.remove(id) }
        do {
            var loaded = try await Loader.load(current)
            guard let index = subscriptions.firstIndex(where: { $0.id == id }) else { return }
            loaded.hidden = subscriptions[index].hidden.intersection(loaded.servers.map(\.id))
            subscriptions[index] = loaded
            failures[id] = nil
            save()
        } catch {
            failures[id] = error.localizedDescription
            throw error
        }
    }

    func refreshAll(olderThan age: TimeInterval = 0) async {
        for item in subscriptions where item.url != nil && Date().timeIntervalSince(item.updated ?? .distantPast) >= age {
            try? await refresh(item.id)
        }
    }

    func remove(_ server: Server) {
        for index in subscriptions.indices where subscriptions[index].servers.contains(where: { $0.id == server.id }) {
            if subscriptions[index].url == nil {
                subscriptions[index].servers.removeAll { $0.id == server.id }
            } else {
                subscriptions[index].hidden.insert(server.id)
            }
        }
        subscriptions.removeAll { $0.url == nil && $0.servers.isEmpty }
        save()
    }

    func restore(_ id: UUID) {
        guard let index = subscriptions.firstIndex(where: { $0.id == id }) else { return }
        subscriptions[index].hidden = []
        save()
    }

    func remove(_ id: UUID) {
        subscriptions.removeAll { $0.id == id }
        save()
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
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("Nyrok/\(About.version)", forHTTPHeaderField: "User-Agent")
        if UserDefaults.standard.bool(forKey: Key.sendsDevice) {
            request.setValue(deviceID, forHTTPHeaderField: "x-hwid")
            request.setValue("iOS", forHTTPHeaderField: "x-device-os")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let http = response as? HTTPURLResponse
        if http?.value(forHTTPHeaderField: "x-hwid-not-supported") != nil { throw StoreError.device }
        if let code = http?.statusCode, !(200..<300).contains(code) { throw StoreError.answer(code) }
        return try parse(String(decoding: data, as: UTF8.self), header: { http?.value(forHTTPHeaderField: $0) }, into: subscription)
    }

    static func parse(_ body: String, header: (String) -> String?, into old: Subscription) throws -> Subscription {
        let found = Import.servers(from: body).map(located)
        guard !found.isEmpty else { throw StoreError.empty }
        let plain = Base64.text(body) ?? body
        let inline = Dictionary(plain.components(separatedBy: .newlines).compactMap { line -> (String, String)? in
            guard line.hasPrefix("#"), let colon = line.firstIndex(of: ":") else { return nil }
            return (line[line.index(after: line.startIndex)..<colon].trimmingCharacters(in: .whitespaces).lowercased(),
                    line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces))
        }, uniquingKeysWith: { first, _ in first })
        func field(_ name: String) -> String? { header(name) ?? inline[name] }
        var result = old
        var seen = Set<String>()
        result.servers = found.filter { seen.insert($0.id).inserted }
        result.hidden = old.hidden.intersection(seen)
        result.updated = Date()
        if let title = field("profile-title") {
            result.title = title.hasPrefix("base64:") ? Base64.text(String(title.dropFirst(7))) ?? title : title.removingPercentEncoding ?? title
        }
        result.support = (field("support-url") ?? field("profile-web-page-url")).flatMap(URL.init)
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

enum Key {
    static let appearance = "appearance"
    static let mode = "mode"
    static let resolver = "resolver"
    static let onDemand = "onDemand"
    static let interval = "interval"
    static let sendsDevice = "sendsDevice"
    static let device = "device"
}

enum About {
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    static let engine = "26.11.9"
    static let source = URL(string: "https://github.com/dimagoldbuzz-jpg/nyrok")
    static let channel: URL? = nil
    static let contact: URL? = nil
}
