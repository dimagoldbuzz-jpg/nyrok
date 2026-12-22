import SwiftUI

@MainActor
final class Store: ObservableObject {
    @Published private(set) var subscriptions: [Subscription] = [] { didSet { index() } }
    @Published private(set) var updating: Set<UUID> = []
    @Published private(set) var failures: [UUID: String] = [:]
    @Published var inbox: String?
    @Published var selectedID: String? { didSet { UserDefaults.standard.set(selectedID, forKey: "selected") } }

    private(set) var servers: [Server] = []
    private var byID: [String: Server] = [:]
    private let file: URL
    private let writer = DispatchQueue(label: "nyrok.store", qos: .utility)
    static let ownTitle = "Мои серверы"

    init() {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        file = folder.appendingPathComponent("servers.json")
        #if DEBUG
        if Demo.isFresh {
            try? FileManager.default.removeItem(at: file)
            Bundle.main.bundleIdentifier.map { UserDefaults.standard.removePersistentDomain(forName: $0) }
        }
        #endif
        selectedID = UserDefaults.standard.string(forKey: "selected")
        if let data = try? Data(contentsOf: file) { subscriptions = (try? JSONDecoder().decode([Subscription].self, from: data)) ?? [] }
        #if DEBUG
        if Demo.isOn { subscriptions = Demo.subscriptions; selectedID = Demo.selected }
        #endif
        index()
    }

    var selected: Server? { selectedID.flatMap { byID[$0] } ?? servers.first }
    var current: Subscription? {
        guard let id = selected?.id else { return subscriptions.first }
        return subscriptions.first { $0.servers.contains { $0.id == id } } ?? subscriptions.first
    }
    var options: Options { Preferences.options(provider: current?.rules) }

    private func index() {
        servers = subscriptions.flatMap(\.visible)
        byID = Dictionary(servers.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private func save() {
        let snapshot = subscriptions
        let file = self.file
        writer.async {
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    func add(_ text: String) async throws {
        switch try Inlet.read(text) {
        case .rules(let rules):
            Preferences.rules = rules
        case .text(let text):
            try await take(text)
        }
    }

    private func take(_ text: String) async throws {
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let links = lines.filter { Store.web($0) != nil }
        let rest = lines.filter { Store.web($0) == nil }.joined(separator: "\n")
        var failure: Error?
        var added = false
        for link in links {
            guard let url = Store.web(link) else { continue }
            do {
                try await subscribe(url)
                added = true
            } catch {
                failure = error
            }
        }
        if !rest.isEmpty {
            do {
                try await keep(rest)
                added = true
            } catch {
                failure = failure ?? error
            }
        }
        save()
        if !added { throw failure ?? StoreError.nothing }
    }

    private static func web(_ text: String) -> URL? {
        guard text.lowercased().hasPrefix("http"), !text.contains(where: \.isWhitespace) else { return nil }
        guard let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else { return nil }
        return url
    }

    private func subscribe(_ url: URL) async throws {
        if let known = subscriptions.first(where: { $0.url == url }) {
            try await refresh(known.id)
            return
        }
        let title = url.fragment.flatMap { $0.removingPercentEncoding }.flatMap { $0.isEmpty ? nil : $0 } ?? url.host ?? "Подписка"
        let loaded = try await Loader.load(Subscription(title: title, url: url))
        withAnimation(Motion.spring) { subscriptions.insert(loaded, at: subscriptions.firstIndex { $0.isPinned != true } ?? subscriptions.count) }
        if selectedID == nil { selectedID = loaded.servers.first?.id }
        Reminder.plan(subscriptions)
    }

    private func keep(_ text: String) async throws {
        let found = await Task.detached { Import.servers(from: text).map(Loader.located) }.value
        if found.isEmpty, text.contains("://"), !text.contains(where: \.isNewline) { _ = try ServerLink(text).server() }
        guard !found.isEmpty else { throw StoreError.nothing }
        var own = subscriptions.first { $0.url == nil } ?? Subscription(title: Store.ownTitle)
        var known = Set(own.servers.map(\.id))
        own.servers += found.filter { known.insert($0.id).inserted }
        own.hidden.subtract(found.map(\.id))
        withAnimation(Motion.spring) {
            if let index = subscriptions.firstIndex(where: { $0.id == own.id }) { subscriptions[index] = own } else { subscriptions.append(own) }
        }
        if selectedID == nil { selectedID = found.first?.id }
    }

    func refresh(_ id: UUID) async throws {
        guard let current = subscriptions.first(where: { $0.id == id }), current.url != nil, !updating.contains(id) else { return }
        updating.insert(id)
        defer { updating.remove(id) }
        do {
            var loaded = try await Loader.load(current)
            guard let index = subscriptions.firstIndex(where: { $0.id == id }) else { return }
            let now = subscriptions[index]
            loaded.hidden = now.hidden.intersection(loaded.servers.map(\.id))
            loaded.isPinned = now.isPinned
            loaded.isCollapsed = now.isCollapsed
            subscriptions[index] = loaded
            failures[id] = nil
            save()
            Reminder.plan(subscriptions)
        } catch {
            failures[id] = error.localizedDescription
            throw error
        }
    }

    func refreshAll() async {
        for item in subscriptions where item.url != nil { try? await refresh(item.id) }
    }

    func refreshOld(every hours: Int) async {
        guard hours > 0 else { return }
        for item in subscriptions where item.url != nil {
            let age = TimeInterval(min(hours, item.every ?? hours)) * 3600
            if Date().timeIntervalSince(item.updated ?? .distantPast) >= age { try? await refresh(item.id) }
        }
    }

    private func change(_ id: UUID, _ edit: (inout Subscription) -> Void) {
        guard let index = subscriptions.firstIndex(where: { $0.id == id }) else { return }
        edit(&subscriptions[index])
        save()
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

    func restore(_ id: UUID) { change(id) { $0.hidden = [] } }

    func collapse(_ id: UUID) { change(id) { $0.isCollapsed = $0.isCollapsed != true } }

    func rename(_ id: UUID, _ title: String) { change(id) { $0.title = title } }

    func pin(_ id: UUID) {
        guard let index = subscriptions.firstIndex(where: { $0.id == id }) else { return }
        var item = subscriptions.remove(at: index)
        item.isPinned = item.isPinned != true
        let edge = subscriptions.firstIndex { $0.isPinned != true } ?? subscriptions.count
        subscriptions.insert(item, at: item.isPinned == true ? 0 : edge)
        save()
    }

    func remove(_ id: UUID) {
        subscriptions.removeAll { $0.id == id }
        failures[id] = nil
        save()
        Reminder.plan(subscriptions)
    }
}
