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
            Globe(place: shown.flatMap(place), isOnline: vpn.state == .on, centerY: 0.4).ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Spacer()
                    Button { sheet = .settings } label: {
                        Image(systemName: "gearshape").font(.system(size: 20)).frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("Настройки")
                }
                .padding(.horizontal, 12)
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
        VStack(spacing: 14) {
            status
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
                .padding(.horizontal, 14)
                .frame(minHeight: 60)
                .background(Color.raised, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if store.selected != nil {
                Button { Task { await vpn.toggle(store.selected) } } label: {
                    Text(action).font(.headline).frame(maxWidth: .infinity, minHeight: 56)
                        .foregroundStyle(vpn.state == .off ? Color.back : Color.ink)
                        .background(vpn.state == .off ? Color.ink : Color.line, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(vpn.state == .stopping)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }

    @ViewBuilder private var status: some View {
        if let problem = vpn.problem {
            Text(problem).font(.subheadline).foregroundStyle(Color.bad).multilineTextAlignment(.center).textSelection(.enabled)
        } else {
            switch vpn.state {
            case .off: Text("Не подключено").font(.subheadline).foregroundStyle(Color.soft)
            case .connecting: Text("Подключаюсь").font(.subheadline).foregroundStyle(Color.soft)
            case .stopping: Text("Отключаюсь").font(.subheadline).foregroundStyle(Color.soft)
            case .on:
                HStack(spacing: 6) {
                    Text("Подключено").foregroundStyle(Color.good)
                    if let since = vpn.since { Text(since, style: .timer).monospacedDigit().foregroundStyle(Color.soft) }
                }
                .font(.subheadline)
            }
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
        return GlobePlace(lat: city?.lat ?? country.lat, lon: city?.lon ?? country.lon, country: country.c, city: city?.n, zoom: Zoom.fit(country.c))
    }
}

enum Zoom {
    private static let counts: [Int: Int] = {
        guard let url = Bundle.main.url(forResource: "dots", withExtension: "bin", subdirectory: "map"), let data = try? Data(contentsOf: url) else { return [:] }
        var counts: [Int: Int] = [:]
        for offset in stride(from: 0, to: data.count - 5, by: 6) where data[offset + 5] == 1 { counts[Int(data[offset + 4]), default: 0] += 1 }
        return counts
    }()

    static func fit(_ code: String) -> Double {
        guard let index = Places.shared.countries.firstIndex(where: { $0.c == code }) else { return 2 }
        let degrees = Double(counts[index] ?? 1).squareRoot() * 0.55
        return max(1.5, min(6.5, 24 / degrees))
    }
}
