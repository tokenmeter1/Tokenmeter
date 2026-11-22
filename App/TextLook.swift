import SwiftUI

/// Text size and contrast (U10), set in Settings › General. The window's text is drawn from `Font.sized(_:)` and
/// `TextLook.pt(_:)` rather than the system text styles, which a Mac doesn't scale, so Small, Default and Large
/// change it everywhere but in the Machine Room's drawings. Higher Contrast lifts the quieter second lines.
///
/// The KDE window has the same setting (Linux/kde/ui/Look/Look.qml) with the same steps and floors.
enum TextLook {
    static let sizeKey = "textSize"
    static let contrastKey = "highContrast"

    enum Size: String, CaseIterable, Identifiable {
        case small, standard = "default", large
        var id: String { rawValue }
        var title: String { self == .small ? "Small" : self == .standard ? "Default" : "Large" }
        var scale: CGFloat { self == .small ? 0.9 : self == .standard ? 1 : 1.2 }
    }

    static var size: Size { Size(rawValue: Prefs.defaults.string(forKey: sizeKey) ?? "") ?? .standard }
    static var highContrast: Bool { Prefs.defaults.bool(forKey: contrastKey) }

    /// A size in points at the chosen text size.
    static func pt(_ points: CGFloat) -> CGFloat { (points * size.scale).rounded() }

    /// The least opacity second lines (`.secondary`) and third lines (`.tertiary`) are drawn at on the navy:
    /// 0.62 and 0.55 keep them at 4.5:1 or better (WCAG AA) on every panel; Higher Contrast lifts them to 7:1.
    static var secondary: Double { highContrast ? 0.85 : 0.62 }
    static var tertiary: Double { highContrast ? 0.75 : 0.55 }

    /// The points of a Mac text style at the default size.
    static func points(_ style: Font.TextStyle) -> CGFloat {
        switch style {
        case .largeTitle: return 26
        case .title: return 22
        case .title2: return 17
        case .title3: return 15
        case .headline, .body: return 13
        case .callout: return 12
        case .subheadline: return 11
        case .footnote, .caption, .caption2: return 10
        @unknown default: return 13
        }
    }
}

extension Font {
    /// A text style at the chosen text size: `.font(.sized(.caption))` in place of `.font(.caption)`.
    static func sized(_ style: Font.TextStyle, design: Font.Design = .default) -> Font {
        .system(size: TextLook.pt(TextLook.points(style)), weight: style == .headline ? .bold : .regular, design: design)
    }
}

/// Applied to the window: rebuilds it when the text size or contrast changes (the fonts read the setting as they
/// are made), and sets the second and third lines' floors.
struct TextLookModifier: ViewModifier {
    @AppStorage(TextLook.sizeKey, store: Prefs.defaults) private var size = TextLook.Size.standard.rawValue
    @AppStorage(TextLook.contrastKey, store: Prefs.defaults) private var highContrast = false

    func body(content: Content) -> some View {
        content
            .foregroundStyle(Color.primary, Color.primary.opacity(TextLook.secondary), Color.primary.opacity(TextLook.tertiary))
            .id("\(size)-\(highContrast)")
    }
}

extension View {
    func textLook() -> some View { modifier(TextLookModifier()) }
}
