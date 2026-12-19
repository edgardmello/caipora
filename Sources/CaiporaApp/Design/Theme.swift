// Caipora - A native macOS file-automation app
// Copyright (C) 2026  Lab421
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program.  If not, see <https://www.gnu.org/licenses/>.

import SwiftUI
import AppKit

/// Caipora's semantic colours. Each one is a system colour, so every view
/// follows the Light/Dark appearance, Increase Contrast and Reduce
/// Transparency without per-view work. Text has no token of its own: views
/// use the system text styles (`.primary`, `.secondary`) directly, which
/// also follow the accent colour chosen in Settings.
@MainActor
enum CaiporaTheme {
    /// The window background, as AppKit draws it.
    static let background = Color(nsColor: .windowBackgroundColor)
    /// Filled container behind grouped content — the same level native
    /// grouped forms and settings panes use for their cards.
    static let surface = Color(nsColor: .controlBackgroundColor)
    /// Hairline around a `surface` container or input field.
    static let surfaceBorder = Color(nsColor: .separatorColor)
    /// Hairline between rows.
    static let divider = Color(nsColor: .separatorColor)
    static let success = Color.green
    static let danger = Color.red

    /// Translucent equivalents for the menu-bar quick panel, which floats on
    /// a system material: an opaque card would read as a block on it.
    static let panelSurface = Color(light: NSColor(white: 1, alpha: 0.72),
                                    dark: NSColor(white: 1, alpha: 0.045))
    static let panelSurfaceBorder = Color(light: NSColor(white: 0, alpha: 0.08),
                                          dark: NSColor(white: 1, alpha: 0.06))

    /// Mutable so the user can pick a preset in Settings. Defaults to the
    /// brand's own green.
    static var accent: Color = AccentPreset.default.color
    /// Text and glyphs drawn on a fill of `accent`.
    static var onAccent: Color = AccentPreset.default.onAccent

    static func apply(_ preset: AccentPreset) {
        accent = preset.color
        onAccent = preset.onAccent
    }
}

private extension Color {
    init(light: NSColor, dark: NSColor) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return isDark ? dark : light
        })
    }
}

private extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

/// Named accent colour choices offered in Settings. `caipora` is the brand's
/// green and the default; `system` follows the accent colour set in System
/// Settings; the others are fixed colours, kept as overrides for anyone who
/// picked one.
enum AccentPreset: String, CaseIterable, Identifiable {
    case caipora, system, blue, purple, pink, red, orange, yellow, green, graphite

    var id: String { rawValue }

    var name: String {
        switch self {
        case .caipora: return "Caipora"
        case .system: return "System"
        case .blue: return "Blue"
        case .purple: return "Purple"
        case .pink: return "Pink"
        case .red: return "Red"
        case .orange: return "Orange"
        case .yellow: return "Yellow"
        case .green: return "Green"
        case .graphite: return "Graphite"
        }
    }

    var color: Color {
        switch self {
        // The brand kit's accent token: Floresta on a light background, a
        // pale sage on a dark one.
        case .caipora: return Color(light: NSColor(hex: 0x123D31), dark: NSColor(hex: 0xA5C9A8))
        case .system: return .accentColor
        case .blue: return Color(red: 0x0A / 255, green: 0x84 / 255, blue: 0xFF / 255)
        case .purple: return Color(red: 0.49, green: 0.42, blue: 0.95)
        case .pink: return Color(red: 1.0, green: 0.18, blue: 0.49)
        case .red: return Color(red: 1.0, green: 0.27, blue: 0.23)
        case .orange: return Color(red: 1.0, green: 0.58, blue: 0.0)
        case .yellow: return Color(red: 1.0, green: 0.80, blue: 0.0)
        case .green: return Color(red: 0.20, green: 0.78, blue: 0.35)
        case .graphite: return Color(red: 0.56, green: 0.56, blue: 0.58)
        }
    }

    /// Text that stays legible on a fill of `color`. The brand's Dark Mode
    /// accent is a pale sage, so its label is the dark ink there.
    var onAccent: Color {
        switch self {
        case .caipora: return Color(light: .white, dark: NSColor(hex: 0x192923))
        default: return .white
        }
    }

    static var `default`: AccentPreset { .caipora }
}

extension View {
    /// A prominent button uses the accent fill when its window is active.
    func onAccent() -> some View {
        modifier(AccentButtonLabel())
    }
}

private struct AccentButtonLabel: ViewModifier {
    @Environment(\.appearsActive) private var appearsActive
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content.foregroundStyle(appearsActive && isEnabled ? CaiporaTheme.onAccent : Color.primary)
    }
}
