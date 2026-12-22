import SwiftUI

@main
struct NyrokApp: App {
    @StateObject private var store = Store()
    @StateObject private var vpn = VPN()
    @StateObject private var pinger = Pinger()
    @AppStorage(Key.appearance) private var appearance = Appearance.system
    @AppStorage(Key.interval) private var interval = 12
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environmentObject(store)
                .environmentObject(vpn)
                .environmentObject(pinger)
                .preferredColorScheme(appearance.scheme)
                .tint(.accent)
        }
        .onChange(of: phase) { phase in
            guard phase == .active else { return }
            Task {
                if let server = store.selected { pinger.measure([server], again: true) }
                await store.refreshOld(every: interval)
            }
        }
    }
}
