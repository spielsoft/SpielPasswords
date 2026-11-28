import SwiftUI

#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Colours for text and small symbols that meet WCAG AA (4.5:1 for text, 3:1 for symbols)
/// on the window, sidebar, and tinted banner backgrounds in both appearances. The system's
/// `.secondary`, `.pink`, `.red`, and `.green` fall short of that on the light appearance
/// (about 3.6:1 for secondary text, 3.1:1 for pink, 3.0:1 for red, 2.0:1 for green on its
/// tint), so text and glyphs that carry meaning use these instead. Backgrounds, tints, and
/// rules keep the system colours.
extension ShapeStyle where Self == Color {
    /// Secondary text: black at 62% in light mode, white at 70% in dark mode.
    static var secondaryText: Color {
        .adaptive(light: (0, 0, 0, 0.62), dark: (1, 1, 1, 0.70))
    }

    /// The duplicate-name note and the pink glyphs on the pink banners.
    static var duplicateText: Color {
        .adaptive(light: (180 / 255, 20 / 255, 60 / 255, 1), dark: (1, 130 / 255, 160 / 255, 1))
    }

    /// Error messages and the remove-login glyph.
    static var errorText: Color {
        .adaptive(light: (190 / 255, 25 / 255, 25 / 255, 1), dark: (1, 115 / 255, 105 / 255, 1))
    }

    /// The "copied" checkmark.
    static var copiedMark: Color {
        .adaptive(light: (10 / 255, 100 / 255, 40 / 255, 1), dark: (48 / 255, 209 / 255, 88 / 255, 1))
    }
}

extension Color {
    typealias RGBA = (Double, Double, Double, Double)

    /// A colour that follows the window's appearance.
    static func adaptive(light: RGBA, dark: RGBA) -> Color {
        #if os(macOS)
        Color(
            nsColor: NSColor(name: nil) { appearance in
                let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                let c = isDark ? dark : light
                return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: c.3)
            })
        #else
        Color(
            uiColor: UIColor { traits in
                let c = traits.userInterfaceStyle == .dark ? dark : light
                return UIColor(red: c.0, green: c.1, blue: c.2, alpha: c.3)
            })
        #endif
    }
}

/// Posts a VoiceOver announcement. A no-op when VoiceOver is off.
@MainActor
func announce(_ text: String) {
    AccessibilityNotification.Announcement(text).post()
}
