import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var vpn: VPN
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
                    Picker("Тема", selection: $appearance) { ForEach(Appearance.allCases, id: \.self) { Text($0.title).tag($0) } }
                }
                Section {
                    Picker("Режим", selection: $mode) {
                        Text("Всё через VPN").tag(Mode.all)
                        Text("Россия напрямую").tag(Mode.russiaDirect)
                    }
                    Picker("DNS", selection: $resolver) {
                        Text("Cloudflare").tag(Resolver.cloudflare)
                        Text("Google").tag(Resolver.google)
                        Text("AdGuard, без рекламы").tag(Resolver.adguard)
                    }
                    Toggle("Автоподключение", isOn: $onDemand).tint(Color.good)
                } footer: {
                    Text("Применится при следующем подключении")
                }
                Section {
                    Picker("Обновлять подписки", selection: $interval) {
                        Text("При каждом запуске").tag(1)
                        Text("Раз в 12 часов").tag(12)
                        Text("Раз в сутки").tag(24)
                        Text("Вручную").tag(0)
                    }
                    Toggle("ID устройства провайдеру", isOn: $sendsDevice).tint(Color.good)
                } footer: {
                    Text("Нужен подпискам с лимитом устройств. Это случайный номер, не номер телефона")
                }
                Section {
                    NavigationLink("Журнал") { JournalView() }
                }
                Section {
                    if let source = About.source { Link("Исходный код", destination: source) }
                    if let channel = About.channel { Link("Канал разработчика", destination: channel) }
                    if let contact = About.contact { Link("Связь со мной", destination: contact) }
                } footer: {
                    Text("Nyrok \(About.version), Xray \(About.engine)")
                }
            }
            .listRowBackground(Color.raised)
            .scrollContentBackground(.hidden)
            .background(Color.back)
            .navigationTitle("Настройки")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } } }
        }
        .foregroundStyle(Color.ink)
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
