import SwiftUI

struct ServersView: View {
    let choose: (Server) -> Void

    @EnvironmentObject private var store: Store
    @EnvironmentObject private var pinger: Pinger
    @Environment(\.dismiss) private var dismiss
    @State private var isScanning = false
    @State private var isAdding = false
    @State private var problem: String?
    @State private var removing: Subscription?

    var body: some View {
        NavigationStack {
            Group {
                if store.subscriptions.isEmpty { empty } else { list }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.back)
            .navigationTitle("Серверы")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    if isAdding { ProgressView() } else if !store.subscriptions.isEmpty {
                        Menu {
                            Button("Вставить из буфера", systemImage: "doc.on.clipboard", action: paste)
                            Button("Сканировать QR", systemImage: "qrcode.viewfinder") { isScanning = true }
                        } label: { Image(systemName: "plus") }
                        .accessibilityLabel("Добавить")
                    }
                }
            }
        }
        .foregroundStyle(Color.ink)
        .fullScreenCover(isPresented: $isScanning) { ScannerView { text in isScanning = false; add(text) } }
        .alert("Не получилось", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("Понятно", role: .cancel) {}
        } message: { Text(problem ?? "") }
        .confirmationDialog("Удалить подписку вместе с серверами?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
            Button("Удалить", role: .destructive) { if let removing { store.remove(removing.id) } }
        }
        .task { await pinger.measure(store.servers) }
    }

    private var empty: some View {
        VStack(spacing: 12) {
            Text("Серверов пока нет").font(.title3.weight(.semibold))
            Text("Скопируй ссылку на подписку или сервер").font(.subheadline).foregroundStyle(Color.soft)
            Button(action: paste) {
                Text("Вставить из буфера").font(.headline).foregroundStyle(Color.back).frame(maxWidth: .infinity, minHeight: 52)
                    .background(Color.ink, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .padding(.top, 12)
            Button("Сканировать QR") { isScanning = true }.font(.headline).frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 32)
    }

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(store.subscriptions) { subscription in
                    header(subscription).padding(.top, 20).padding(.bottom, 8)
                    ForEach(subscription.visible) { server in
                        row(server)
                        if server.id != subscription.visible.last?.id { Rectangle().fill(Color.line).frame(height: 1).padding(.leading, 44) }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
        }
        .refreshable {
            await store.refreshAll()
            await pinger.measure(store.servers)
        }
    }

    private func header(_ item: Subscription) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(item.title).font(.title3.weight(.semibold)).lineLimit(1)
                Spacer()
                if store.updating.contains(item.id) { ProgressView().controlSize(.small) }
                Menu {
                    if item.url != nil { Button("Обновить", systemImage: "arrow.clockwise") { refresh(item.id) } }
                    if let support = item.support { Link(destination: support) { Label("Поддержка", systemImage: "questionmark.circle") } }
                    if !item.hidden.isEmpty { Button("Вернуть удалённые: \(item.hidden.count)", systemImage: "arrow.uturn.backward") { store.restore(item.id) } }
                    Button("Удалить", systemImage: "trash", role: .destructive) { removing = item }
                } label: {
                    Image(systemName: "ellipsis").frame(width: 44, height: 32, alignment: .trailing).contentShape(Rectangle())
                }
                .accessibilityLabel("Действия с подпиской")
            }
            if let failure = store.failures[item.id] {
                Text(failure).font(.footnote).foregroundStyle(Color.bad)
            }
            if let details = details(item) {
                Text(details).font(.footnote).foregroundStyle(isExpired(item) ? Color.bad : Color.soft)
            }
            if let used = item.used, let total = item.total {
                GeometryReader { space in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.line)
                        Capsule().fill(Color.ink).frame(width: max(3, space.size.width * min(1, Double(used) / Double(total))))
                    }
                }
                .frame(height: 3)
                .accessibilityHidden(true)
            }
        }
    }

    private func isExpired(_ item: Subscription) -> Bool { item.expires.map { $0 < Date() } ?? false }

    private func details(_ item: Subscription) -> String? {
        var parts: [String] = []
        if let expires = item.expires {
            let day = expires.formatted(.dateTime.day().month(.wide).year().locale(Locale(identifier: "ru")))
            parts.append(isExpired(item) ? "Закончилась \(day)" : "До \(day)")
        }
        if let used = item.used {
            parts.append(item.total.map { "\(gigabytes(used)) из \(gigabytes($0)) ГБ" } ?? "\(gigabytes(used)) ГБ, без лимита")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func gigabytes(_ bytes: Int64) -> String {
        let value = Double(bytes) / 1_073_741_824
        return value.formatted(.number.precision(.fractionLength(0...(value < 10 ? 1 : 0))).locale(Locale(identifier: "ru")))
    }

    private func row(_ server: Server) -> some View {
        Button { choose(server) } label: {
            HStack(spacing: 12) {
                Flag(code: server.country)
                VStack(alignment: .leading, spacing: 1) {
                    Text(server.title).font(.body.weight(server.id == store.selected?.id ? .semibold : .regular)).lineLimit(1)
                    if let subtitle = server.subtitle { Text(subtitle).font(.footnote).foregroundStyle(Color.soft).lineLimit(1) }
                }
                Spacer(minLength: 8)
                PingLabel(ping: pinger.results[server.id])
                Image(systemName: "checkmark").font(.footnote.weight(.bold)).opacity(server.id == store.selected?.id ? 1 : 0)
            }
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(server.id == store.selected?.id ? .isSelected : [])
        .contextMenu {
            if !server.isJSON { Button("Скопировать ссылку", systemImage: "link") { UIPasteboard.general.string = server.raw } }
            Button("Скопировать JSON", systemImage: "curlybraces") { UIPasteboard.general.string = try? server.json() }
            Button("Удалить", systemImage: "trash", role: .destructive) { store.remove(server) }
        }
    }

    private func paste() {
        guard let text = UIPasteboard.general.string, !text.isEmpty else {
            problem = "В буфере нет текста"
            return
        }
        add(text)
    }

    private func add(_ text: String) {
        isAdding = true
        Task {
            defer { isAdding = false }
            do {
                try await store.add(text)
                await pinger.measure(store.servers)
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    private func refresh(_ id: UUID) {
        Task { try? await store.refresh(id) }
    }
}
