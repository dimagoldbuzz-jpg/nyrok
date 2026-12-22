import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var vpn: VPN
    @EnvironmentObject private var store: Store
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Key.appearance) private var appearance = Appearance.system
    @AppStorage(Key.mode) private var mode = Mode.all
    @AppStorage(Key.resolver) private var resolver = Resolver.cloudflare
    @AppStorage(Key.onDemand) private var onDemand = false
    @AppStorage(Key.interval) private var interval = 12
    @AppStorage(Key.sendsDevice) private var sendsDevice = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    profile.frame(maxWidth: .infinity).listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                }
                if let item = store.current, item.day != nil || item.traffic != nil {
                    Section {
                        if let day = item.day { LabeledValue(label: item.isExpired ? "закончилась" : "действует до", value: day, color: item.isExpired ? .bad : .accent) }
                        if let traffic = item.traffic {
                            VStack(spacing: 10) {
                                LabeledValue(label: "трафик", value: traffic)
                                if let part = item.part { TrafficBar(part: part) }
                            }
                        }
                        if let server = store.selected { LabeledValue(label: "сервер", value: server.title) }
                    }
                }
                Section {
                    Picker(selection: $appearance) { ForEach(Appearance.allCases, id: \.self) { Text($0.title).tag($0) } } label: { RowLabel("Тема", "circle.lefthalf.filled", 0x32ADE6) }
                }
                Section {
                    Picker(selection: $mode) {
                        Text("Всё").tag(Mode.all)
                        Text("Кроме России").tag(Mode.russiaDirect)
                    } label: { RowLabel("Через VPN", "arrow.triangle.branch", 0x34C759) }
                    Picker(selection: $resolver) {
                        Text("Cloudflare").tag(Resolver.cloudflare)
                        Text("Google").tag(Resolver.google)
                        Text("AdGuard").tag(Resolver.adguard)
                    } label: { RowLabel("DNS", "network", 0x0A84FF) }
                    Toggle(isOn: $onDemand) { RowLabel("Автоподключение", "bolt.fill", 0xFF9F0A) }.tint(Color(UIColor(hex: 0x34C759)))
                } footer: {
                    Text("Применится при следующем подключении")
                }
                Section {
                    Picker(selection: $interval) {
                        Text("Раз в час").tag(1)
                        Text("Раз в 12 часов").tag(12)
                        Text("Раз в сутки").tag(24)
                        Text("Вручную").tag(0)
                    } label: { RowLabel("Обновление", "arrow.clockwise", 0xAF52DE) }
                    Toggle(isOn: $sendsDevice) { RowLabel("ID устройства", "iphone", 0x5E5CE6) }.tint(Color(UIColor(hex: 0x34C759)))
                } footer: {
                    Text("ID нужен подпискам с лимитом устройств. Это случайный номер, не номер телефона")
                }
                Section {
                    NavigationLink { JournalView() } label: { RowLabel("Журнал", "doc.text", 0x8E8E93) }
                }
                Section {
                    if let source = About.source { Link(destination: source) { RowLabel("Исходный код", "chevron.left.forwardslash.chevron.right", 0x8E8E93) } }
                    if let channel = About.channel { Link(destination: channel) { RowLabel("Канал разработчика", "megaphone.fill", 0xFF9F0A) } }
                    if let contact = About.contact { Link(destination: contact) { RowLabel("Связь со мной", "paperplane.fill", 0x0A84FF) } }
                } footer: {
                    Text("Nyrok \(About.version), Xray \(About.engine)")
                }
            }
            .tint(Color.soft)
            .scrollContentBackground(.hidden)
            .background(Color.back)
            .navigationTitle("Настройки")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { CloseButton { dismiss() } } }
        }
        .preferredColorScheme(appearance.scheme)
        .onChange(of: appearance) { $0.applyIcon() }
    }

    private var profile: some View {
        VStack(spacing: 4) {
            Image("Mark").resizable().scaledToFit().padding(20).frame(width: 100, height: 100).background(Color.raised, in: Circle())
                .accessibilityHidden(true)
                .padding(.bottom, 8)
            Text(store.current?.title ?? "Nyrok").font(.system(size: 28, weight: .medium)).foregroundStyle(Color.ink).lineLimit(1)
            Text(caption).font(.system(size: 17)).foregroundStyle(Color.soft)
            if let item = store.current, let url = item.url {
                HStack(spacing: 8) {
                    tile("обновить", "arrow.clockwise") { Task { try? await store.refresh(item.id) } }
                        .disabled(store.updating.contains(item.id))
                    tile("ссылка", "link") { UIPasteboard.general.string = url.absoluteString }
                    if let support = item.support { tile("поддержка", "questionmark.circle") { openURL(support) } }
                }
                .padding(.top, 16)
            }
        }
        .padding(.bottom, 4)
    }

    private var caption: String {
        guard let item = store.current else { return "Подписки пока нет" }
        if store.updating.contains(item.id) { return "обновляется" }
        return item.isExpired ? "подписка закончилась" : vpn.state == .on ? "подключено" : "не подключено"
    }

    private func tile(_ title: String, _ icon: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 20, weight: .medium)).frame(height: 24)
                Text(title).font(.system(size: 11))
            }
            .foregroundStyle(Color.accent)
            .frame(maxWidth: .infinity, minHeight: 58)
            .contentShape(Rectangle())
            .glass(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

struct JournalView: View {
    @EnvironmentObject private var vpn: VPN
    @State private var text: String?

    var body: some View {
        ScrollView {
            Text(text ?? "Журнал доступен, пока VPN подключён").font(.system(.footnote, design: .monospaced))
                .foregroundStyle(text == nil ? Color.soft : Color.ink).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading).padding(16)
        }
        .background(Color.back)
        .navigationTitle("Журнал")
        .toolbar {
            if let text { ToolbarItem(placement: .primaryAction) { Button("Скопировать") { UIPasteboard.general.string = text } } }
        }
        .task { text = await vpn.journal() }
        .refreshable { text = await vpn.journal() }
    }
}
