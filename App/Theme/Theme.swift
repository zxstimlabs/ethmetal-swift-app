import CoreText
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// JetBrains Mono in black and white, as the web app has it. Red is only for things that went wrong.
enum Theme {
    static let radius: CGFloat = 10
    static let hairline = Color.primary.opacity(0.14)
    static let fill = Color.primary.opacity(0.06)

    #if os(iOS)
    /// The page: white on light, black on dark.
    static let background = Color(.systemBackground)
    /// A switch that's on. Its knob is white, so on dark it can't be.
    static let toggle = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.55, alpha: 1) : .black })
    #else
    static let toggle = Color(NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(white: 0.55, alpha: 1) : .black })
    static let background = Color(NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .black : .white })
    #endif

    /// Registers the bundled faces. Call before anything is drawn.
    static func registerFonts() {
        let urls = JetBrainsMono.allCases.compactMap { Bundle.main.url(forResource: $0.rawValue, withExtension: "ttf") }
        CTFontManagerRegisterFontURLs(urls as CFArray, .process, true, nil)
    }

    /// The bars and segmented controls that UIKit draws. The Mac's are left as the system has them.
    static func configureAppearance() {
        #if os(iOS)
        func font(_ face: JetBrainsMono, _ style: UIFont.TextStyle, _ size: CGFloat) -> UIFont {
            UIFontMetrics(forTextStyle: style).scaledFont(for: UIFont(name: face.rawValue, size: size) ?? .preferredFont(forTextStyle: style))
        }
        let bar = UINavigationBar.appearance()
        bar.titleTextAttributes = [.font: font(.semiBold, .headline, 15)]
        bar.largeTitleTextAttributes = [.font: font(.bold, .largeTitle, 30)]
        UISegmentedControl.appearance().setTitleTextAttributes([.font: font(.medium, .footnote, 12)], for: .normal)
        UITabBarItem.appearance().setTitleTextAttributes([.font: UIFont(name: JetBrainsMono.medium.rawValue, size: 10) ?? .systemFont(ofSize: 10)], for: .normal)
        #endif
    }
}

enum JetBrainsMono: String, CaseIterable {
    case regular = "JetBrainsMono-Regular"
    case medium = "JetBrainsMono-Medium"
    case semiBold = "JetBrainsMono-SemiBold"
    case bold = "JetBrainsMono-Bold"

    init(_ weight: Font.Weight) {
        self = switch weight {
        case .medium: .medium
        case .semibold: .semiBold
        case .bold, .heavy, .black: .bold
        default: .regular
        }
    }
}

extension Font {
    /// JetBrains Mono at a text style's size, growing with Dynamic Type. Monospaced glyphs run wide, so
    /// each style is a little smaller than the system's.
    static func mono(_ style: Font.TextStyle = .body, weight: Font.Weight = .regular) -> Font {
        let size: CGFloat = switch style {
        case .largeTitle: 34
        case .title: 25
        case .title2: 20
        case .title3: 17
        case .headline, .body: 15
        case .callout: 14
        case .subheadline: 13
        case .footnote: 12
        case .caption: 11
        case .caption2: 10
        default: 15
        }
        return .custom(JetBrainsMono(weight).rawValue, size: size, relativeTo: style)
    }
}
