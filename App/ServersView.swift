import CoreImage.CIFilterBuiltins
import SwiftUI

struct ServersView: View {
    let choose: (Server) -> Void

    @EnvironmentObject private var store: Store
    @EnvironmentObject private var pinger: Pinger
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Key.order) private var order = Order.provider
    @State private var isScanning = false
    @State private var isTyping = false
    @State private var isAdding = false
    @State private var typed = ""
    @State private var query = ""
    @State private var problem: String?
    @State private var removing: Subscription?
    @State private var renaming: Subscription?
    @State private var shared: Shared?
    @State private var opened: [UUID: Int] = [:]

    private static let page = 100

    private struct Shared: Identifiable {
        let title: String
        let text: String
        var id: String { text }
    }

    var body: some View {
        NavigationStack {
            list
                .navigationTitle("Серверы")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { CloseButton { dismiss() } }
                    ToolbarItem(placement: .primaryAction) {
                        Menu {
                            Picker("Порядок", selection: $order) { ForEach(Order.allCases, id: \.self) { Text($0.title).tag($0) } }
                        } label: {
                            Image(systemName: "arrow.up.arrow.down")
                        }
                        .tint(Color.ink)
                        .accessibilityLabel("Порядок серверов")
                    }
                }
                .modifier(Search(isOn: store.servers.count > 20, query: $query))
        }
        .foregroundStyle(Color.ink)
        .sheet(isPresented: $isScanning) { ScannerView { text in isScanning = false; add(text) }.card() }
        .sheet(item: $shared) { QRView(title: $0.title, text: $0.text).presentationDetents([.medium, .large]).card() }
        .alert("Не получилось", isPresented: shows($problem)) {
            Button("Понятно", role: .cancel) {}
        } message: { Text(problem ?? "") }
        .alert("Ссылка", isPresented: $isTyping) {
            TextField("https:// или vless://", text: $typed).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Отмена", role: .cancel) {}
            Button("Добавить") { add(typed) }
        } message: { Text("Подписка, сервер или JSON") }
        .alert("Название", isPresented: shows($renaming)) {
            TextField("Название", text: $typed)
            Button("Отмена", role: .cancel) {}
            Button("Сохранить") { if let renaming, !typed.isEmpty { store.rename(renaming.id, typed) } }
        }
        .confirmationDialog("Удалить подписку вместе с серверами?", isPresented: shows($removing), titleVisibility: .visible) {
            Button("Удалить", role: .destructive) { if let removing { withAnimation(Motion.spring) { store.remove(removing.id) } } }
            Button("Отмена", role: .cancel) {}
        }
        .task { measure() }
        .task(id: store.inbox) {
            guard let text = store.inbox else { return }
            store.inbox = nil
            add(text)
        }
    }

    private func shows<T>(_ value: Binding<T?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }

    private var list: some View {
        List {
            if query.isEmpty {
                Section {
                    action("Вставить из буфера", "Paste", paste)
                    action("Сканировать QR", "Scan") { isScanning = true }
                    action("Ввести вручную", "Type") { typed = ""; isTyping = true }
                } footer: {
                    if store.subscriptions.isEmpty { Text("Скопируй ссылку на подписку или сервер") }
                }
                .disabled(isAdding)
            }
            ForEach(store.subscriptions) { block($0) }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.back)
        .overlay {
            if isAdding {
                ProgressView().controlSize(.large).padding(28).glass(RoundedRectangle(cornerRadius: 26, style: .continuous))
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
            }
        }
        .animation(Motion.fade, value: isAdding)
        .refreshable {
            await store.refreshAll()
            measure(again: true)
        }
    }

    @ViewBuilder private func block(_ item: Subscription) -> some View {
        let isCollapsed = item.isCollapsed == true && query.isEmpty
        let all = isCollapsed ? [] : arranged(item)
        let count = opened[item.id] ?? ServersView.page
        if query.isEmpty || !all.isEmpty {
            if query.isEmpty, item.hasPlan, !isCollapsed {
                Section { PlanRows(item: item) } header: { header(item, isCollapsed) } footer: { note(item) }
                Section { rows(all, count, item) }
            } else {
                Section { rows(all, count, item) } header: { header(item, isCollapsed) } footer: { if query.isEmpty, !isCollapsed { note(item) } }
            }
        }
    }

    @ViewBuilder private func rows(_ all: [Server], _ count: Int, _ item: Subscription) -> some View {
        ForEach(all.prefix(count)) { row($0) }
        if all.count > count {
            Button("Показать ещё \(min(ServersView.page, all.count - count))") {
                opened[item.id] = count + ServersView.page
                pinger.measure(Array(all.dropFirst(count).prefix(ServersView.page)))
            }
            .foregroundStyle(Color.accent)
        }
    }

    @ViewBuilder private func note(_ item: Subscription) -> some View {
        if let failure = store.failures[item.id] {
            Text(failure).foregroundStyle(Color.bad)
        } else if let announce = item.announce {
            if let link = item.announceLink {
                Link(destination: link) { Text(announce).foregroundStyle(Color.soft).multilineTextAlignment(.leading) }
            } else {
                Text(announce)
            }
        }
    }

    private func arranged(_ item: Subscription) -> [Server] {
        var list = item.visible
        if !query.isEmpty { list = list.filter { $0.name.localizedCaseInsensitiveContains(query) || $0.title.localizedCaseInsensitiveContains(query) } }
        switch order {
        case .provider: return list
        case .name: return list.map { ($0.title, $0) }.sorted { $0.0.localizedCompare($1.0) == .orderedAscending }.map(\.1)
        case .ping:
            return list.enumerated().map { offset, server -> (Int, Int, Server) in
                switch pinger.settled[server.id] {
                case .value(let time): return (time, offset, server)
                case .lost: return (Int.max, offset, server)
                default: return (Int.max - 1, offset, server)
                }
            }.sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map(\.2)
        }
    }

    private func action(_ title: String, _ icon: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack(spacing: 13) {
                Image(icon).resizable().scaledToFit().frame(width: 28, height: 28)
                Text(title)
            }
            .foregroundStyle(Color.accent)
            .frame(minHeight: 30)
        }
    }

    private func header(_ item: Subscription, _ isCollapsed: Bool) -> some View {
        HStack(spacing: 4) {
            Button {
                Haptic.pick()
                withAnimation(Motion.spring) { store.collapse(item.id) }
            } label: {
                HStack(spacing: 6) {
                    if item.isPinned == true { Image(systemName: "pin.fill").font(.caption2).foregroundStyle(Color.soft) }
                    Text(item.title).font(.system(size: 17, weight: .semibold)).foregroundStyle(Color.ink).lineLimit(1)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Color.soft).rotationEffect(.degrees(isCollapsed ? 0 : 90))
                }
                .frame(minHeight: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(item.title)
            .accessibilityHint(isCollapsed ? "Развернуть" : "Свернуть")
            Spacer(minLength: 4)
            if store.updating.contains(item.id) { ProgressView().controlSize(.small) }
            Button {
                Haptic.tap()
                pinger.measure(Array(arranged(item).prefix(max(opened[item.id] ?? 0, ServersView.page))), again: true)
            } label: {
                Image(systemName: "speedometer").font(.system(size: 17)).foregroundStyle(Color.soft).frame(width: 40, height: 36).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Проверить пинг")
            Menu { menu(item) } label: {
                Image(systemName: "ellipsis").font(.system(size: 17)).foregroundStyle(Color.soft).frame(width: 36, height: 36).contentShape(Rectangle())
            }
            .accessibilityLabel("Действия с подпиской")
        }
        .textCase(nil)
        .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 4, trailing: 0))
    }

    @ViewBuilder private func menu(_ item: Subscription) -> some View {
        if item.url != nil { Button("Обновить", systemImage: "arrow.clockwise") { refresh(item.id) } }
        Button("Выбрать быстрый", systemImage: "bolt") { fastest(item) }
        Button(item.isPinned == true ? "Открепить" : "Закрепить", systemImage: item.isPinned == true ? "pin.slash" : "pin") { withAnimation(Motion.spring) { store.pin(item.id) } }
        Button("Переименовать", systemImage: "pencil") { typed = item.title; renaming = item }
        if let url = item.url {
            Button("Скопировать ссылку", systemImage: "link") { UIPasteboard.general.string = url.absoluteString; Haptic.done() }
            Button("Показать QR", systemImage: "qrcode") { shared = Shared(title: item.title, text: url.absoluteString) }
        }
        if let page = item.page { Link(destination: page) { Label("Сайт", systemImage: "safari") } }
        if let support = item.support { Link(destination: support) { Label("Поддержка", systemImage: "questionmark.circle") } }
        if !item.hidden.isEmpty { Button("Вернуть удалённые: \(item.hidden.count)", systemImage: "arrow.uturn.backward") { withAnimation(Motion.spring) { store.restore(item.id) } } }
        Button("Удалить", systemImage: "trash", role: .destructive) { removing = item }
    }

    private func row(_ server: Server) -> some View {
        let isChosen = server.id == store.selected?.id
        return Button {
            Haptic.pick()
            choose(server)
        } label: {
            HStack(spacing: 12) {
                Flag(code: server.country)
                VStack(alignment: .leading, spacing: 1) {
                    Text(server.title).font(.body).lineLimit(1)
                    if let subtitle = server.subtitle { Text(subtitle).font(.footnote).foregroundStyle(Color.soft).lineLimit(1) }
                }
                Spacer(minLength: 8)
                PingLabel(ping: pinger.results[server.id])
                if isChosen { Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(Color.accent) }
            }
            .foregroundStyle(Color.ink)
            .frame(minHeight: 38)
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("server")
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .contextMenu {
            Button("Проверить пинг", systemImage: "speedometer") { pinger.measure([server], again: true) }
            if !server.isJSON {
                Button("Скопировать ссылку", systemImage: "link") { UIPasteboard.general.string = server.raw; Haptic.done() }
                Button("Показать QR", systemImage: "qrcode") { shared = Shared(title: server.title, text: server.raw) }
            }
            Button("Скопировать JSON", systemImage: "curlybraces") { UIPasteboard.general.string = try? server.json(); Haptic.done() }
            Button("Удалить", systemImage: "trash", role: .destructive) { withAnimation(Motion.spring) { store.remove(server) } }
        }
    }

    private func measure(again: Bool = false) {
        for item in store.subscriptions where item.isCollapsed != true {
            pinger.measure(Array(arranged(item).prefix(ServersView.page)), again: again)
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
                Haptic.done()
                measure()
            } catch {
                Haptic.fail()
                problem = error.localizedDescription
            }
        }
    }

    private func refresh(_ id: UUID) {
        Task {
            do { try await store.refresh(id); Haptic.done() } catch { Haptic.fail() }
            measure()
        }
    }

    private func fastest(_ item: Subscription) {
        isAdding = true
        Task {
            let server = await pinger.fastest(of: item.visible)
            isAdding = false
            if let server { choose(server) } else { problem = "Ни один сервер не ответил" }
        }
    }
}

private struct Search: ViewModifier {
    let isOn: Bool
    @Binding var query: String

    func body(content: Content) -> some View {
        if isOn {
            content.searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Поиск")
        } else {
            content
        }
    }
}

struct QRView: View {
    let title: String
    let text: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let image = QRView.draw(text) {
                    Image(uiImage: image).interpolation(.none).resizable().scaledToFit().padding(20)
                        .background(RoundedRectangle(cornerRadius: 26, style: .continuous).fill(.white))
                        .frame(maxWidth: 300).padding(24)
                        .accessibilityLabel("QR-код")
                } else {
                    Text("Ссылка слишком длинная для QR").foregroundStyle(Color.soft)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.back)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { CloseButton { dismiss() } }
                ToolbarItem(placement: .primaryAction) { ShareLink(item: text).tint(Color.ink) }
            }
        }
    }

    private static func draw(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "L"
        guard let output = filter.outputImage, let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: image)
    }
}
