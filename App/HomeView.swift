import SwiftUI

struct HomeView: View {
    private enum Sheet: String, Identifiable {
        case servers
        case settings
        var id: String { rawValue }
    }

    @EnvironmentObject private var store: Store
    @EnvironmentObject private var vpn: VPN
    @EnvironmentObject private var pinger: Pinger
    @State private var sheet: Sheet?
    @State private var shown: Server?

    var body: some View {
        ZStack {
            Color.back.ignoresSafeArea()
            Globe(place: shown.flatMap(place), isOnline: vpn.state == .on, centerY: 0.42).ignoresSafeArea()
            VStack(spacing: 0) {
                ZStack {
                    status.padding(.horizontal, 16).frame(minHeight: 44).glass(Capsule())
                    HStack {
                        Spacer()
                        Button { sheet = .settings } label: {
                            Image(systemName: "gearshape").font(.system(size: 19)).frame(width: 44, height: 44).glass(Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Настройки")
                    }
                }
                .padding(.horizontal, 16)
                Spacer()
                panel
            }
        }
        .foregroundStyle(Color.ink)
        .fullScreenCover(item: $sheet) { sheet in
            switch sheet {
            case .servers: ServersView(choose: choose)
            case .settings: SettingsView()
            }
        }
        .onAppear {
            shown = store.selected
            #if DEBUG
            sheet = Sheet(rawValue: Demo.screen)
            #endif
        }
        .onChange(of: sheet) { value in
            guard value == nil else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { shown = store.selected }
        }
    }

    private var panel: some View {
        VStack(spacing: 12) {
            if let problem = vpn.problem {
                Text(problem).font(.subheadline).foregroundStyle(Color.bad).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(16)
                    .glass(RoundedRectangle(cornerRadius: 26, style: .continuous))
            }
            Button { sheet = .servers } label: {
                HStack(spacing: 12) {
                    if let server = store.selected {
                        Flag(code: server.country)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(server.title).font(.headline).lineLimit(1)
                            if let subtitle = server.subtitle { Text(subtitle).font(.footnote).foregroundStyle(Color.soft).lineLimit(1) }
                        }
                        Spacer(minLength: 8)
                        PingLabel(ping: pinger.results[server.id])
                    } else {
                        Text("Добавить подписку").font(.headline)
                        Spacer()
                    }
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.soft)
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 64)
                .contentShape(Rectangle())
                .glass(RoundedRectangle(cornerRadius: 26, style: .continuous))
            }
            .buttonStyle(.plain)
            if store.selected != nil {
                Button { Task { await vpn.toggle(store.selected) } } label: {
                    Text(action).font(.system(size: 17, weight: .semibold)).frame(maxWidth: .infinity, minHeight: 52)
                        .foregroundStyle(vpn.state == .off ? Color.white : Color.ink)
                        .contentShape(Capsule())
                        .glass(Capsule(), tint: vpn.state == .off ? .accent : nil)
                }
                .buttonStyle(.plain)
                .disabled(vpn.state == .stopping)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }

    @ViewBuilder private var status: some View {
        switch vpn.state {
        case .off: Text("Не подключено").font(.subheadline.weight(.medium))
        case .connecting: Text("Подключаюсь").font(.subheadline.weight(.medium))
        case .stopping: Text("Отключаюсь").font(.subheadline.weight(.medium))
        case .on:
            HStack(spacing: 6) {
                Text("Подключено").foregroundStyle(Color.good)
                if let since = vpn.since { Text(since, style: .timer).monospacedDigit().fixedSize() }
            }
            .font(.subheadline.weight(.medium))
        }
    }

    private var action: String {
        switch vpn.state {
        case .off: return "Подключить"
        case .connecting: return "Отменить"
        case .on: return "Отключить"
        case .stopping: return "Отключаюсь"
        }
    }

    private func choose(_ server: Server) {
        let changed = server.id != store.selected?.id
        store.selectedID = server.id
        sheet = nil
        if changed { Task { await vpn.move(to: server) } }
    }

    private func place(_ server: Server) -> GlobePlace? {
        guard let country = Places.shared.country(server.country) else { return nil }
        let city = Places.shared.city(server.city, in: country.c)
        return GlobePlace(lat: city?.lat ?? country.lat, lon: city?.lon ?? country.lon, country: country.c, city: city?.n, span: country.s)
    }
}
