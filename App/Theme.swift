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
            case .none, .unknown: Text("нет данных").foregroundStyle(Color.soft)
            case .measuring: ProgressView().controlSize(.small)
            case .lost: Text("нет ответа").foregroundStyle(Color.bad)
            case .value(let ms): Text("\(ms) мс").foregroundStyle(ms < 120 ? Color.good : ms < 250 ? Color.middling : Color.bad)
            }
        }
        .font(.subheadline.monospacedDigit())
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
}

struct CloseButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) { Image(systemName: "xmark") }.tint(Color.ink).accessibilityLabel("Закрыть")
    }
}

struct RowLabel: View {
    let title: String
    let icon: String
    let color: UInt32

    init(_ title: String, _ icon: String, _ color: UInt32) {
        self.title = title
        self.icon = icon
        self.color = color
    }

    var body: some View {
        HStack(spacing: 13) {
            Image(systemName: icon).font(.system(size: 16, weight: .medium)).foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(Color(UIColor(hex: color)), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)
            Text(title).foregroundStyle(Color.ink)
        }
    }
}

struct LabeledValue: View {
    let label: String
    let value: String
    var color = Color.accent

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.system(size: 14)).foregroundStyle(Color.ink)
            Text(value).font(.system(size: 17)).foregroundStyle(color).lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .contextMenu { Button("Скопировать", systemImage: "doc.on.doc") { UIPasteboard.general.string = value } }
    }
}

struct TrafficBar: View {
    let part: Double

    var body: some View {
        GeometryReader { space in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.line)
                Capsule().fill(part < 0.9 ? Color.accent : Color.bad).frame(width: max(4, space.size.width * min(1, part)))
            }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}
