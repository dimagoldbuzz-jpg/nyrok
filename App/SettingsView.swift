import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: Store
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
                if let item = store.current {
                    Section {
                        LabeledValue(label: "подписка", value: item.title)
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
                    Picker(selection: $appearance) { ForEach(Appearance.allCases, id: \.self) { Text($0.title).tag($0) } } label: { Text("Тема") }
                }
                Section {
                    Picker(selection: $mode) {
                        Text("Всё").tag(Mode.all)
                        Text("Кроме России").tag(Mode.russiaDirect)
                    } label: { Text("Через VPN") }
                    Picker(selection: $resolver) {
                        Text("Cloudflare").tag(Resolver.cloudflare)
                        Text("Google").tag(Resolver.google)
                        Text("AdGuard").tag(Resolver.adguard)
                    } label: { Text("DNS") }
                    Toggle(isOn: $onDemand) { Text("Автоподключение") }.tint(Color(UIColor(hex: 0x34C759)))
                } footer: {
                    Text("Применится при следующем подключении")
                }
                Section {
                    Picker(selection: $interval) {
                        Text("Раз в час").tag(1)
                        Text("Раз в 12 часов").tag(12)
                        Text("Раз в сутки").tag(24)
                        Text("Вручную").tag(0)
                    } label: { Text("Обновление") }
                    Toggle(isOn: $sendsDevice) { Text("ID устройства") }.tint(Color(UIColor(hex: 0x34C759)))
                } footer: {
                    Text("ID нужен подпискам с лимитом устройств. Это случайный номер, не номер телефона")
                }
                Section {
                    NavigationLink { JournalView() } label: { Text("Журнал") }
                }
                Section {
                    if let source = About.source { Link(destination: source) { Text("Исходный код").foregroundStyle(Color.accent) } }
                    if let channel = About.channel { Link(destination: channel) { Text("Канал разработчика").foregroundStyle(Color.accent) } }
                    if let contact = About.contact { Link(destination: contact) { Text("Связь со мной").foregroundStyle(Color.accent) } }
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
