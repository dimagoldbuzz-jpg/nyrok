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
    static let back = dynamic(0xF1F2F4, 0x121316)
    static let raised = dynamic(0xFFFFFF, 0x1D1E22)
    static let line = dynamic(0xDFE1E5, 0x2A2C31)
    static let ink = dynamic(0x16171A, 0xF2F3F5)
    static let soft = dynamic(0x686C74, 0x9A9EA7)
    static let good = dynamic(0x1E9E55, 0x3CCB7A)
    static let middling = dynamic(0xB07A00, 0xE8B23A)
    static let bad = dynamic(0xD13B3B, 0xF0625F)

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
