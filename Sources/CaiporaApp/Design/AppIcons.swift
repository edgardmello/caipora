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

import AppKit

/// Bundled brand assets: the app icon (`Resources/AppIcon.png`, also shown in
/// the Dock, the quick panel and About) and the menu bar glyphs
/// (`Resources/caipora-active-template@1x.png` and its 2x, 3x and paused
/// counterparts).
@MainActor
enum AppIcons {
    static let appIcon: NSImage? = loadImage("AppIcon")
    static let menuBarGlyphSize = NSSize(width: 24, height: 20)

    /// A brand glyph for the menu bar, 24 × 20 pt. The bundle carries it in
    /// black with alpha at 1x, 2x and 3x; the three go into one image at the
    /// same point size, so AppKit draws the one that matches the screen.
    /// `nil` when the bundle doesn't carry it, so the caller can fall back to
    /// a system symbol.
    static func menuBarGlyph(paused: Bool) -> NSImage? {
        let name = paused ? "caipora-paused-template" : "caipora-active-template"
        let image = NSImage(size: menuBarGlyphSize)
        for scale in [1, 2, 3] {
            guard let url = resourceURL("\(name)@\(scale)x"), let bitmap = NSImageRep(contentsOf: url) as? NSBitmapImageRep else { continue }
            bitmap.size = menuBarGlyphSize
            image.addRepresentation(bitmap)
        }
        return image.representations.isEmpty ? nil : image
    }

    private static func loadImage(_ name: String) -> NSImage? {
        resourceURL(name).flatMap { NSImage(contentsOf: $0) }
    }

    private static func resourceURL(_ name: String) -> URL? {
        let candidates: [URL?] = [
            Bundle.module.url(forResource: name, withExtension: "png"),
            Bundle.module.url(forResource: name, withExtension: "png", subdirectory: "Resources"),
            Bundle.main.resourceURL?.appendingPathComponent("Caipora_CaiporaApp.bundle/Resources/\(name).png"),
            Bundle.main.resourceURL?.appendingPathComponent("Caipora_CaiporaApp.bundle/Resources/Resources/\(name).png"),
            Bundle.main.resourceURL?.appendingPathComponent("Caipora_CaiporaApp.bundle/Contents/Resources/\(name).png"),
            Bundle.main.resourceURL?.appendingPathComponent("Caipora_CaiporaApp.bundle/Contents/Resources/Resources/\(name).png"),
            Bundle.main.resourceURL?.appendingPathComponent("\(name).png"),
            Bundle.main.bundleURL.appendingPathComponent("Resources/\(name).png")
        ]

        return candidates.compactMap { $0 }.first { FileManager.default.fileExists(atPath: $0.path) }
    }
}
