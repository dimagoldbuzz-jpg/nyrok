import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Key.appearance) private var appearance = Appearance.system
    @AppStorage(Key.mode) private var mode = Mode.all
    @AppStorage(Key.resolver) private var resolver = Resolver.cloudflare
    @AppStorage(Key.onDemand) private var onDemand = false
    @AppStorage(Key.start) private var start = Start.none
    @AppStorage(Key.ping) private var ping = PingKind.proxy
    @AppStorage(Key.interval) private var interval = 12
    @AppStorage(Key.sendsDevice) private var sendsDevice = false
    @AppStorage(Key.reminds) private var reminds = false
    @AppStorage(Key.agent) private var agent = ""

    var body: some View {
        NavigationStack {
            Form {
                if let item = store.current {
                    Section {
                        InfoRow(title: "Подписка", value: item.title)
                        PlanRows(item: item)
                    }
                }
                Section {
                    Picker("Тема", selection: $appearance) { ForEach(Appearance.allCases, id: \.self) { Text($0.title).tag($0) } }
                }
                Section {
                    Picker("Через VPN", selection: $mode) {
                        Text("Всё").tag(Mode.all)
                        Text("Кроме России").tag(Mode.russiaDirect)
                    }
                    NavigationLink("Свои правила") { RulesView() }
                    Picker("DNS", selection: $resolver) {
                        Text("Cloudflare").tag(Resolver.cloudflare)
                        Text("Google").tag(Resolver.google)
                        Text("AdGuard").tag(Resolver.adguard)
                    }
                    NavigationLink("Дополнительно") { AdvancedView() }
                } footer: {
                    Text("Применится при следующем подключении")
                }
                Section {
                    Picker("При открытии", selection: $start) { ForEach(Start.allCases, id: \.self) { Text($0.title).tag($0) } }
                    toggle("Держать включённым", $onDemand)
                    Picker("Пинг", selection: $ping) { ForEach(PingKind.allCases, id: \.self) { Text($0.title).tag($0) } }
                } footer: {
                    Text("Пинг через сервер показывает, что сервер правда работает")
                }
                Section {
                    Picker("Обновление", selection: $interval) {
                        Text("Раз в час").tag(1)
                        Text("Раз в 12 часов").tag(12)
                        Text("Раз в сутки").tag(24)
                        Text("Вручную").tag(0)
                    }
                    toggle("Напомнить об окончании", $reminds)
                    toggle("ID устройства", $sendsDevice)
                    HStack {
                        Text("User-Agent")
                        TextField("Nyrok/\(About.version)", text: $agent).multilineTextAlignment(.trailing).foregroundStyle(Color.soft)
                            .textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.done)
                    }
                } footer: {
                    Text("ID нужен подпискам с лимитом устройств. Это случайный номер, не номер телефона")
                }
                Section {
                    NavigationLink("Журнал") { JournalView() }
                }
                Section {
                    if let source = About.source { LinkRow(title: "Исходный код", url: source) }
                    if let channel = About.channel { LinkRow(title: "Канал разработчика", url: channel) }
                    if let contact = About.contact { LinkRow(title: "Связь со мной", url: contact) }
                } footer: {
                    Text("Nyrok \(About.version), Xray \(About.engine)")
                }
            }
            .tint(Color.soft)
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background(Color.back)
            .navigationTitle("Настройки")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { CloseButton { dismiss() } } }
        }
        .preferredColorScheme(appearance.scheme)
        .onChange(of: appearance) { $0.applyIcon() }
        .onChange(of: reminds) { isOn in
            Task {
                if isOn, await !Reminder.ask() { reminds = false }
                Reminder.plan(store.subscriptions)
            }
        }
    }
}

private func toggle(_ title: String, _ value: Binding<Bool>) -> some View {
    Toggle(title, isOn: value).tint(Color(UIColor(hex: 0x34C759)))
}

struct RulesView: View {
    @AppStorage(Key.usesProviderRules) private var usesProvider = true
    @State private var direct = ""
    @State private var proxy = ""
    @State private var block = ""
    @State private var isGlobal = true

    var body: some View {
        Form {
            field("Без VPN", $direct)
            field("Через VPN", $proxy)
            field("Блокировать", $block)
            Section {
                toggle("Остальное через VPN", $isGlobal)
                toggle("Правила подписки", $usesProvider)
            } footer: {
                Text("Сайт или IP на строку. Например, example.com или 10.0.0.0/8")
            }
        }
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(Color.back)
        .navigationTitle("Свои правила")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            let rules = Preferences.rules
            direct = rules.direct.joined(separator: "\n")
            proxy = rules.proxy.joined(separator: "\n")
            block = rules.block.joined(separator: "\n")
            isGlobal = rules.isGlobal
        }
        .onDisappear {
            var rules = Rules(direct: direct, proxy: proxy, block: block)
            rules.isGlobal = isGlobal
            Preferences.rules = rules
        }
    }

    private func field(_ title: String, _ text: Binding<String>) -> some View {
        Section {
            TextField("example.com", text: text, axis: .vertical).lineLimit(1...8).keyboardType(.URL)
                .textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityIdentifier(title)
        } header: {
            Text(title).textCase(nil)
        }
    }
}

struct AdvancedView: View {
    @AppStorage(Key.fragments) private var fragments = false
    @AppStorage(Key.packets) private var packets = "tlshello"
    @AppStorage(Key.length) private var length = "100-200"
    @AppStorage(Key.delay) private var delay = "10-20"
    @AppStorage(Key.mux) private var mux = false
    @AppStorage(Key.mtu) private var mtu = 1500
    @AppStorage(Key.everything) private var everything = false
    @AppStorage(Key.hidesLocal) private var hidesLocal = true
    @AppStorage(Key.hidesPush) private var hidesPush = true

    var body: some View {
        Form {
            Section {
                toggle("Фрагментация", $fragments.animation(Motion.spring))
                if fragments {
                    Picker("Пакеты", selection: $packets) {
                        Text("tlshello").tag("tlshello")
                        Text("1-3").tag("1-3")
                        Text("1-5").tag("1-5")
                    }
                    range("Длина", $length)
                    range("Задержка, мс", $delay)
                }
            } footer: {
                Text("Делит начало соединения на части. Помогает, если сервер блокируют")
            }
            Section {
                toggle("Mux", $mux)
                Picker("MTU", selection: $mtu) { ForEach([1280, 1360, 1420, 1500], id: \.self) { Text(String($0)).tag($0) } }
            }
            Section {
                toggle("Весь трафик в туннель", $everything)
                toggle("Локальная сеть без VPN", $hidesLocal)
                toggle("Уведомления Apple без VPN", $hidesPush)
            } footer: {
                Text("Если интернет пропал после включения первого пункта, выключи его")
            }
        }
        .tint(Color.soft)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(Color.back)
        .navigationTitle("Дополнительно")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func range(_ title: String, _ text: Binding<String>) -> some View {
        HStack {
            Text(title)
            TextField("", text: text).multilineTextAlignment(.trailing).keyboardType(.numbersAndPunctuation)
                .foregroundStyle(Fragment.isRange(text.wrappedValue) ? Color.soft : Color.bad).accessibilityLabel(title)
        }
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
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let text { ToolbarItem(placement: .primaryAction) { Button("Скопировать") { UIPasteboard.general.string = text; Haptic.done() } } }
        }
        .task { text = await vpn.journal() }
        .refreshable { text = await vpn.journal() }
    }
}
