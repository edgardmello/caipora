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
import SwiftUI
import Combine
import CaiporaCore

/// Menu-bar item: Caipora glyph with a status mark. Clicking it shows
/// a SwiftUI quick panel (`QuickPanelView`) styled as a dark glass popover,
/// in place of the old plain `NSMenu`.
@MainActor
final class StatusBarController: NSObject {
    private let statusItem: NSStatusItem
    private let model: AppModel
    private let updater: UpdaterManager
    private let onOpenMainWindow: () -> Void
    private var popover: NSPopover?
    private var localDismissMonitor: Any?
    private var globalDismissMonitor: Any?
    private var pausedSubscription: AnyCancellable?
    private var updateSubscription: AnyCancellable?
    private var visibilitySubscription: AnyCancellable?
    private var healthSubscription: AnyCancellable?
    private var appearanceObservation: NSKeyValueObservation?

    init(model: AppModel, updater: UpdaterManager, onOpenMainWindow: @escaping () -> Void) {
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.model = model
        self.updater = updater
        self.onOpenMainWindow = onOpenMainWindow
        super.init()

        statusItem.isVisible = model.showMenuBarIcon

        if let button = statusItem.button {
            button.image = Self.glyph(paused: model.paused, needsAttention: model.health.needsAttention, updateAvailable: updater.updateAvailable)
            button.image?.isTemplate = false
            button.target = self
            button.action = #selector(togglePopover)
        }

        pausedSubscription = model.$paused.sink { [weak self] paused in
            self?.refreshGlyph(paused: paused)
        }
        updateSubscription = updater.$updateAvailable.sink { [weak self] _ in
            guard let self else { return }
            self.refreshGlyph(paused: self.model.paused)
        }
        healthSubscription = model.health.$issues.sink { [weak self] _ in
            guard let self else { return }
            // `$issues` fires before the new value is stored.
            DispatchQueue.main.async { self.refreshGlyph(paused: self.model.paused) }
        }
        // The glyph is drawn in the colour the menu bar gives its own glyphs,
        // which flips with the system appearance.
        appearanceObservation = NSApp.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.refreshGlyph(paused: self?.model.paused ?? false) }
        }
        visibilitySubscription = model.$showMenuBarIcon
            .removeDuplicates()
            .sink { [weak self] isVisible in
                self?.setVisible(isVisible)
            }
    }

    private func refreshGlyph(paused: Bool) {
        statusItem.button?.image = Self.glyph(paused: paused, needsAttention: model.health.needsAttention, updateAvailable: updater.updateAvailable)
        statusItem.button?.toolTip = paused
            ? "Caipora — watching is paused"
            : (model.health.needsAttention ? "Caipora — needs attention" : "Caipora — watching")
    }

    private func setVisible(_ isVisible: Bool) {
        if !isVisible {
            closePopover()
        }
        statusItem.isVisible = isVisible
    }

    @objc private func togglePopover() {
        if let popover, popover.isShown {
            popover.performClose(nil)
            return
        }

        let panel = QuickPanelView(
            onOpenMainWindow: { [weak self] in
                self?.popover?.performClose(nil)
                self?.onOpenMainWindow()
            },
            onQuit: { NSApp.terminate(nil) }
        )
        .environmentObject(model)
        .environmentObject(updater)
        .tint(CaiporaTheme.accent)

        let newPopover = NSPopover()
        newPopover.contentViewController = NSHostingController(rootView: panel)
        newPopover.behavior = .transient
        newPopover.delegate = self
        popover = newPopover

        if let button = statusItem.button {
            newPopover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            startDismissEventMonitors()
        }
    }

    private func startDismissEventMonitors() {
        stopDismissEventMonitors()

        localDismissMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            self?.closePopoverIfClickIsOutside(event)
            return event
        }

        globalDismissMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                self?.closePopover()
            }
        }
    }

    private func stopDismissEventMonitors() {
        if let localDismissMonitor {
            NSEvent.removeMonitor(localDismissMonitor)
            self.localDismissMonitor = nil
        }
        if let globalDismissMonitor {
            NSEvent.removeMonitor(globalDismissMonitor)
            self.globalDismissMonitor = nil
        }
    }

    private func closePopoverIfClickIsOutside(_ event: NSEvent) {
        guard let popover, popover.isShown else { return }
        if event.window == popover.contentViewController?.view.window { return }
        if let button = statusItem.button, event.window == button.window {
            let point = button.convert(event.locationInWindow, from: nil)
            if button.bounds.contains(point) { return }
        }
        closePopover()
    }

    private func closePopover() {
        guard let popover, popover.isShown else { return }
        popover.performClose(nil)
    }

    /// Menu bar glyph: the brand's eye, filled with the colour the menu bar
    /// gives its own glyphs, with a status mark composited in the bottom-right
    /// corner — a green dot while watching, a yellow triangle when attention
    /// is needed — and, when an update is available, a larger orange badge
    /// with a white ring overlapping the top-right corner so it reads at a
    /// glance. Paused swaps the eye for the brand's paused glyph, which
    /// carries a pause sign in that corner, so the state is read from the
    /// shape and not from colour alone. Not a template image, because of the
    /// coloured marks.
    private static func glyph(paused: Bool, needsAttention: Bool, updateAvailable: Bool) -> NSImage {
        let template = AppIcons.menuBarGlyph(paused: paused)
        let size = AppIcons.menuBarGlyphSize
        let bounds = NSRect(origin: .zero, size: size)
        let image = NSImage(size: size)
        image.lockFocus()
        if let eye = template ?? fallbackEyeGlyph() {
            let rect = NSRect(x: (size.width - eye.size.width) / 2, y: (size.height - eye.size.height) / 2,
                              width: eye.size.width, height: eye.size.height)
            eye.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
            menuBarTextColor().setFill()
            bounds.fill(using: .sourceAtop)
        } else {
            menuBarTextColor().set()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 4, dy: 3), xRadius: 3, yRadius: 3).fill()
        }

        // Without the brand glyph there is no pause sign, so the fallback
        // keeps a red dot for it.
        let dotSize: CGFloat = 6
        if !paused || template == nil {
            let dotImage = needsAttention && !paused
                ? ringedTriangle(color: .systemYellow, size: dotSize)
                : dot(color: paused ? .systemRed : .systemGreen, size: dotSize)
            dotImage.draw(at: NSPoint(x: size.width - dotSize - 1, y: 1), from: .zero, operation: .sourceOver, fraction: 1)
        }
        if updateAvailable {
            let badgeSize: CGFloat = 8
            let badgeImage = ringedDot(color: .systemOrange, size: badgeSize)
            badgeImage.draw(
                at: NSPoint(x: size.width - badgeSize, y: size.height - badgeSize),
                from: .zero, operation: .sourceOver, fraction: 1
            )
        }
        image.unlockFocus()
        return image
    }

    private static func fallbackEyeGlyph() -> NSImage? {
        NSImage(systemSymbolName: "eye.fill", accessibilityDescription: "Caipora")?
            .withSymbolConfiguration(.init(pointSize: 16, weight: .regular))
    }

    /// The colour the menu bar gives its own glyphs, so the eye reads on a
    /// light bar as well as on a dark one.
    private static func menuBarTextColor() -> NSColor {
        NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .white : .black
    }

    private static func dot(color: NSColor, size: CGFloat) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size))
        image.lockFocus()
        color.setFill()
        NSBezierPath(ovalIn: NSRect(x: 0, y: 0, width: size, height: size)).fill()
        image.unlockFocus()
        return image
    }

    /// A filled dot with a white ring around it, so it stays legible against
    /// both light and dark menu bars instead of blending into the glyph.
    private static func ringedDot(color: NSColor, size: CGFloat) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size))
        image.lockFocus()
        NSColor.white.setFill()
        NSBezierPath(ovalIn: NSRect(x: 0, y: 0, width: size, height: size)).fill()
        let inset = size * 0.18
        color.setFill()
        NSBezierPath(ovalIn: NSRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)).fill()
        image.unlockFocus()
        return image
    }

    /// A triangle with a white ring, so "needs attention" is told apart from
    /// the round "watching" dot by its shape and not only by its colour.
    private static func ringedTriangle(color: NSColor, size: CGFloat) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size))
        image.lockFocus()
        NSColor.white.setFill()
        triangle(in: NSRect(x: 0, y: 0, width: size, height: size)).fill()
        let inset = size * 0.22
        color.setFill()
        triangle(in: NSRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)).fill()
        image.unlockFocus()
        return image
    }

    /// An upward-pointing triangle whose corners are rounded by a stroke
    /// with round joins; the caller's fill colour is used, and the shape
    /// stays inside `rect`.
    private static func triangle(in rect: NSRect) -> NSBezierPath {
        let radius = max(rect.width * 0.12, 0.5)
        let path = NSBezierPath()
        path.move(to: NSPoint(x: rect.midX, y: rect.maxY - radius))
        path.line(to: NSPoint(x: rect.maxX - radius, y: rect.minY + radius))
        path.line(to: NSPoint(x: rect.minX + radius, y: rect.minY + radius))
        path.close()
        path.lineJoinStyle = .round
        path.lineWidth = radius * 2
        path.stroke()
        return path
    }
}

extension StatusBarController: NSPopoverDelegate {
    func popoverDidClose(_ notification: Notification) {
        stopDismissEventMonitors()
    }
}
