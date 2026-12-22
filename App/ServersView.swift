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
            list
                .navigationTitle("Серверы")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { CloseButton { dismiss() } } }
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

    private var list: some View {
        List {
            Section {
                action("Вставить из буфера", "doc.on.clipboard", paste)
                action("Сканировать QR", "qrcode.viewfinder") { isScanning = true }
            } footer: {
                if store.subscriptions.isEmpty { Text("Скопируй ссылку на подписку или сервер") }
            }
            .disabled(isAdding)
            ForEach(store.subscriptions) { item in
                Section {
                    if item.day != nil || item.traffic != nil { plan(item) }
                    ForEach(item.visible) { row($0) }
                } header: {
                    header(item)
                } footer: {
                    if let failure = store.failures[item.id] { Text(failure).foregroundStyle(Color.bad) }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.back)
        .overlay { if isAdding { ProgressView().controlSize(.large) } }
        .refreshable {
            await store.refreshAll()
            await pinger.measure(store.servers)
        }
    }

    private func action(_ title: String, _ icon: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack(spacing: 13) {
                Image(systemName: icon).font(.system(size: 19)).frame(width: 30)
                Text(title)
            }
            .foregroundStyle(Color.accent)
            .frame(minHeight: 30)
        }
    }

    private func plan(_ item: Subscription) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                if let day = item.day { LabeledValue(label: item.isExpired ? "закончилась" : "действует до", value: day, color: item.isExpired ? .bad : .accent) }
                if let traffic = item.traffic { LabeledValue(label: "трафик", value: traffic) }
            }
            if let part = item.part { TrafficBar(part: part) }
        }
        .padding(.vertical, 4)
    }

    private func header(_ item: Subscription) -> some View {
        HStack(spacing: 8) {
            Text(item.title).lineLimit(1)
            Spacer()
            if store.updating.contains(item.id) { ProgressView().controlSize(.small) }
            Menu {
                if item.url != nil { Button("Обновить", systemImage: "arrow.clockwise") { refresh(item.id) } }
                if let support = item.support { Link(destination: support) { Label("Поддержка", systemImage: "questionmark.circle") } }
                if !item.hidden.isEmpty { Button("Вернуть удалённые: \(item.hidden.count)", systemImage: "arrow.uturn.backward") { store.restore(item.id) } }
                Button("Удалить", systemImage: "trash", role: .destructive) { removing = item }
            } label: {
                Image(systemName: "ellipsis").font(.body).frame(width: 44, height: 28, alignment: .trailing).contentShape(Rectangle())
            }
            .accessibilityLabel("Действия с подпиской")
        }
        .textCase(nil)
    }

    private func row(_ server: Server) -> some View {
        Button { choose(server) } label: {
            HStack(spacing: 12) {
                Flag(code: server.country)
                VStack(alignment: .leading, spacing: 1) {
                    Text(server.title).font(.body).lineLimit(1)
                    if let subtitle = server.subtitle { Text(subtitle).font(.footnote).foregroundStyle(Color.soft).lineLimit(1) }
                }
                Spacer(minLength: 8)
                PingLabel(ping: pinger.results[server.id])
                if server.id == store.selected?.id { Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(Color.accent) }
            }
            .foregroundStyle(Color.ink)
            .frame(minHeight: 38)
            .contentShape(Rectangle())
        }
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
