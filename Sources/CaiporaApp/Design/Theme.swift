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
/// also follow the user's accent colour.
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
    /// accent colour chosen in System Settings.
    static var accent: Color = AccentPreset.default.color

    static func apply(_ preset: AccentPreset) {
        accent = preset.color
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

/// Named accent colour choices offered in Settings. `system` follows the
/// accent colour set in System Settings and is the default; the others are
/// Caipora's own fixed colours, kept as overrides for anyone who picked one.
enum AccentPreset: String, CaseIterable, Identifiable {
    case system, blue, purple, pink, red, orange, yellow, green, graphite

    var id: String { rawValue }

    var name: String {
        switch self {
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

    static var `default`: AccentPreset { .system }
}
