import SwiftUI

enum Appearance: String, CaseIterable {
    case system
    case light
    case dark

    var title: String {
        switch self {
        case .system: return "Как в системе"
        case .light: return "Светлая"
        case .dark: return "Тёмная"
        }
    }

    var scheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    var icon: String? {
        switch self {
        case .system: return nil
        case .light: return "IconLight"
        case .dark: return "IconDark"
        }
    }

    @MainActor func applyIcon() {
        let app = UIApplication.shared
        guard app.supportsAlternateIcons, app.alternateIconName != icon else { return }
        app.setAlternateIconName(icon)
    }
}

extension Color {
    static let accent = dynamic(0x0088FF, 0x0088FF)
    static let back = dynamic(0xEFEFF4, 0x000000)
    static let raised = dynamic(0xFFFFFF, 0x1C1C1D)
    static let line = dynamic(0xE5E5EA, 0x313135)
    static let ink = dynamic(0x000000, 0xFFFFFF)
    static let soft = dynamic(0x8E8E93, 0x98989E)
    static let good = dynamic(0x1E9E55, 0x3CCB7A)
    static let middling = dynamic(0xB07A00, 0xE8B23A)
    static let bad = dynamic(0xFF3B30, 0xEB5545)

    private static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(UIColor { UIColor(hex: $0.userInterfaceStyle == .dark ? dark : light) })
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
}

struct Flag: View {
    let code: String?
    var size: CGFloat = 32

    var body: some View {
        Group {
            if let code, let image = Flag.image(code) {
                Image(uiImage: image).resizable()
            } else {
                Image(systemName: "globe").font(.system(size: size * 0.55)).foregroundStyle(Color.soft)
                    .frame(width: size, height: size).background(Color.line)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: size * 0.22, style: .continuous).strokeBorder(Color.ink.opacity(0.12), lineWidth: 0.5) }
        .accessibilityHidden(true)
    }

    private static let cache = NSCache<NSString, UIImage>()

    private static func image(_ code: String) -> UIImage? {
        if let ready = cache.object(forKey: code as NSString) { return ready }
        guard let path = Bundle.main.path(forResource: code, ofType: "png", inDirectory: "flags"),
              let image = UIImage(contentsOfFile: path) else { return nil }
        cache.setObject(image, forKey: code as NSString)
        return image
    }
}

struct PingLabel: View {
    let ping: Ping?

    var body: some View {
        Group {
            switch ping {
            case .none, .unknown: EmptyView()
            case .measuring: ProgressView().controlSize(.small)
            case .lost: Text("нет ответа").foregroundStyle(Color.bad)
            case .value(let time): Text("\(time) мс").foregroundStyle(PingLabel.color(time)).contentTransition(.numericText())
            }
        }
        .font(.subheadline.monospacedDigit())
        .fixedSize()
        .animation(Motion.fade, value: ping)
    }

    private static func color(_ time: Int) -> Color {
        let isWhole = PingKind.current == .proxy
        return time < (isWhole ? 300 : 120) ? .good : time < (isWhole ? 700 : 250) ? .middling : .bad
    }
}

enum Motion {
    static let spring = Animation.interpolatingSpring(mass: 3, stiffness: 1000, damping: 500)
    static let bounce = Animation.interpolatingSpring(mass: 5, stiffness: 900, damping: 104)
    static let fade = Animation.easeInOut(duration: 0.2)
}

enum Haptic {
    @MainActor static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    @MainActor static func pick() { UISelectionFeedbackGenerator().selectionChanged() }
    @MainActor static func done() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    @MainActor static func fail() { UINotificationFeedbackGenerator().notificationOccurred(.error) }
}

struct Press: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(configuration.isPressed ? .easeOut(duration: 0.12) : Motion.bounce, value: configuration.isPressed)
    }
}

extension View {
    @ViewBuilder func glass<S: Shape>(_ shape: S, tint: Color? = nil) -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(.regular.tint(tint).interactive(), in: shape)
        } else {
            background { tint.map { AnyView(shape.fill($0)) } ?? AnyView(shape.fill(.ultraThinMaterial)) }
                .overlay { shape.stroke(.white.opacity(0.18), lineWidth: 0.5) }
        }
    }

    @ViewBuilder func card() -> some View {
        if #available(iOS 26.0, *) {
            self
        } else if #available(iOS 16.4, *) {
            presentationCornerRadius(38)
        } else {
            self
        }
    }
}

struct CloseButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) { Image(systemName: "xmark") }.tint(Color.ink).accessibilityLabel("Закрыть")
    }
}

struct InfoRow: View {
    let title: String
    let value: String
    var color = Color.soft

    var body: some View {
        HStack(spacing: 12) {
            Text(title).foregroundStyle(Color.ink)
            Spacer(minLength: 8)
            Text(value).foregroundStyle(color).multilineTextAlignment(.trailing)
        }
        .font(.system(size: 17))
        .accessibilityElement(children: .combine)
    }
}

struct LinkRow: View {
    let title: String
    let url: URL

    var body: some View {
        Link(destination: url) {
            HStack {
                Text(title).foregroundStyle(Color.ink)
                Spacer()
                Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.soft)
            }
        }
    }
}

struct TrafficRow: View {
    let used: Int64
    let limit: Int64
    let part: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(Subscription.size(used)).font(.system(size: 22, weight: .semibold)).foregroundStyle(Color.ink)
                Text("из \(Subscription.size(limit))").font(.system(size: 15)).foregroundStyle(Color.soft)
                Spacer(minLength: 8)
                Text(part < 1 ? "осталось \(Subscription.size(limit - used))" : "закончились").font(.system(size: 15)).foregroundStyle(part < 0.9 ? Color.soft : .bad)
            }
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            TrafficBar(part: part)
        }
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
    }
}

struct TrafficBar: View {
    let part: Double
    @State private var shown = 0.0

    var body: some View {
        let color = part < 0.9 ? Color.accent : Color.bad
        GeometryReader { space in
            ZStack(alignment: .leading) {
                Capsule().fill(color.opacity(0.2))
                Capsule().fill(color).frame(width: max(6, space.size.width * min(1, shown)))
            }
        }
        .frame(height: 6)
        .onAppear { withAnimation(Motion.spring.delay(0.15)) { shown = part } }
        .onChange(of: part) { part in withAnimation(Motion.spring) { shown = part } }
        .accessibilityHidden(true)
    }
}

struct PlanRows: View {
    let item: Subscription

    var body: some View {
        if let limit = item.limit, let part = item.part {
            TrafficRow(used: item.used ?? 0, limit: limit, part: part)
        } else if let used = item.used {
            InfoRow(title: "Трафик", value: "\(Subscription.size(used)), без лимита")
        }
        if let day = item.day {
            InfoRow(title: item.isExpired ? "Закончилась" : "Действует до", value: day, color: item.isExpired ? .bad : .soft)
            if let days = item.daysLeft, (0..<8).contains(days), !item.isExpired {
                InfoRow(title: "Осталось", value: days == 0 ? "меньше дня" : Subscription.days(days), color: .bad)
            }
        }
    }
}
