import AppKit
import SwiftUI

/// App-wide design tokens. TonoTap has ONE accent colour; red, orange and green
/// are reserved for error, warning and success (use the system colours).
enum AppColors {
    /// Deep teal #0F766E in light mode, lighter #5FB3AB in dark mode so it
    /// keeps 4.5:1 contrast as text on both backgrounds.
    static let brand = Color(
        nsColor: NSColor(name: "TonoTapAccent") { appearance in
            let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return dark
                ? NSColor(srgbRed: 0.373, green: 0.702, blue: 0.671, alpha: 1)
                : NSColor(srgbRed: 0.059, green: 0.463, blue: 0.431, alpha: 1)
        })

    /// Low-opacity accent fill for selected rows, chips and icon tiles.
    static let brandTint = brand.opacity(0.13)

    /// Window canvas behind the sidebar (desktop shell).
    static let canvas = dynamic(light: (0.957, 0.957, 0.961), dark: (0.055, 0.055, 0.063))
    /// The one content panel and floating surfaces.
    static let panel = dynamic(light: (1, 1, 1), dark: (0.110, 0.110, 0.118))
    /// Text and icons on a solid brand fill (reversed selection).
    static let onBrand = dynamic(light: (1, 1, 1), dark: (0.02, 0.10, 0.09))
    /// Fixed colour per speaker, by order of first appearance (approved:
    /// speaker 1 blue, speaker 2 orange; later speakers continue the set).
    static func speaker(_ index: Int) -> Color {
        let set: [((Double, Double, Double), (Double, Double, Double))] = [
            ((0.184, 0.435, 0.859), (0.416, 0.659, 1.000)),  // #2F6FDB / #6AA8FF
            ((0.769, 0.416, 0.102), (0.961, 0.639, 0.361)),  // #C46A1A / #F5A35C
            ((0.180, 0.545, 0.341), (0.400, 0.800, 0.560)),
            ((0.557, 0.357, 0.839), (0.722, 0.573, 1.000)),
            ((0.792, 0.255, 0.471), (0.973, 0.494, 0.678)),
            ((0.400, 0.400, 0.420), (0.700, 0.700, 0.720)),
        ]
        let pair = set[index % set.count]
        return dynamic(light: pair.0, dark: pair.1)
    }
    /// Grouped rows on the panel (settings cards).
    static let card = dynamic(light: (0.969, 0.969, 0.973), dark: (0.141, 0.141, 0.149))
    /// Hairline borders between surfaces.
    static let line = dynamic(light: (0, 0, 0, 0.09), dark: (1, 1, 1, 0.10))

    private static func dynamic(light: (Double, Double, Double, Double), dark: (Double, Double, Double, Double)) -> Color {
        Color(
            nsColor: NSColor(name: nil) { appearance in
                let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                let c = isDark ? dark : light
                return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: c.3)
            })
    }

    private static func dynamic(light: (Double, Double, Double), dark: (Double, Double, Double)) -> Color {
        dynamic(light: (light.0, light.1, light.2, 1), dark: (dark.0, dark.1, dark.2, 1))
    }
}

enum AppMetrics {
    static let windowMinWidth: CGFloat = 900
    static let windowMinHeight: CGFloat = 600
    static let rowRadius: CGFloat = 8
    static let groupRadius: CGFloat = 10
    /// Horizontal page padding; the header and the page content share it so
    /// their edges line up on both sides (owner note, 2026-12-17).
    static let pagePad: CGFloat = 20
    static let sidebarWidth: CGFloat = 240
    static let railWidth: CGFloat = 68
    /// Below this window width the sidebar collapses to an icon rail.
    static let railBelowWidth: CGFloat = 1000
    /// Room kept free for the window buttons, which stay top-left in both languages.
    static let windowButtonsInset: CGFloat = 64
    static let panelRadius: CGFloat = 10
    /// How far a grouped Form insets its cards beyond the page padding (measured on macOS 26).
    static let formInsetCorrection: CGFloat = 34
}

// MARK: - Flat surfaces (owner decision 2026-12-16: no Liquid Glass anywhere)

extension View {
    /// Flat floating surface: panel colour with a hairline border.
    func appGlass<S: Shape>(in shape: S) -> some View {
        self.background(AppColors.panel, in: shape)
            .overlay(shape.stroke(AppColors.line, lineWidth: 1))
    }

    /// The one prominent action of a view: solid accent button.
    func appProminentButton() -> some View {
        self.buttonStyle(.borderedProminent).tint(AppColors.brand)
    }

    /// Secondary button.
    func appGlassButton() -> some View {
        self.buttonStyle(.bordered)
    }
}
