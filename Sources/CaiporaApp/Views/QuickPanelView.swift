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
import CaiporaCore

/// The menu-bar quick panel: header with status badge, a "Watching" master
/// switch, watched-folder toggles, and an activity summary. Deep editing
/// (rules, conditions, actions) stays in the main window; this is the
/// glanceable surface.
struct QuickPanelView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var updater: UpdaterManager
    let onOpenMainWindow: () -> Void
    let onQuit: () -> Void
    @State private var totalRuleCount = 0

    var body: some View {
        ZStack {
            // `.popover` (unlike `.hudWindow`) follows the system/app
            // appearance instead of always rendering dark, so the panel
            // stays legible in Light mode.
            VisualEffectBlur(material: .popover, blendingMode: .behindWindow)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(CaiporaTheme.background.opacity(0.55))
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(CaiporaTheme.surfaceBorder, lineWidth: 1)

            VStack(alignment: .leading, spacing: 14) {
                header

                if updater.updateAvailable {
                    UpdateAvailableBanner(
                        version: updater.latestVersion,
                        isInstalling: updater.isInstalling,
                        action: updater.installUpdate
                    )
                }

                BusyItemRow()

                HealthIssuesCard(health: model.health, onOpenMainWindow: onOpenMainWindow, onShowActivity: {
                    model.detailRoute = .history
                    onOpenMainWindow()
                })

                GlassCard {
                    ToggleRow(
                        title: "Watching",
                        subtitle: localized(model.paused ? "Paused — new files are ignored" : "Watching folders — rules run automatically"),
                        isOn: watchingBinding
                    )
                }

                if !model.folders.isEmpty {
                    SectionLabel(title: "Watched Folders")
                    GlassCard {
                        VStack(spacing: 0) {
                            ForEach(model.folders, id: \.id) { folder in
                                QuickFolderRow(folder: folder, isOn: folderBinding(folder))
                                if folder.id != model.folders.last?.id {
                                    Divider().overlay(CaiporaTheme.divider).padding(.leading, 50)
                                }
                            }
                        }
                    }
                }

                SectionLabel(title: "Overview")
                GlassCard {
                    HStack(spacing: 0) {
                        QuickCount(value: model.folders.count, label: "Folders")
                        Divider().overlay(CaiporaTheme.divider).frame(height: 28)
                        QuickCount(value: totalRuleCount, label: "Rules")
                        Divider().overlay(CaiporaTheme.divider).frame(height: 28)
                        QuickCount(value: model.historyTotalCount, label: "History")
                    }
                    .padding(.vertical, 10)
                }

                SectionLabel(title: "Recent Activity")
                QuickActivityFeed(db: model.db)

                Divider().overlay(CaiporaTheme.divider)

                HStack(spacing: 8) {
                    QuickPanelFooterButton(title: "Open Caipora", systemImage: "arrow.up.forward.app", action: onOpenMainWindow)
                    QuickPanelFooterButton(title: "Quit", systemImage: "power", action: onQuit)
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
            .padding(.top, 14)
            .frame(width: 320)
        }
        .padding(1)
        .onAppear {
            model.reloadFolders()
            model.reloadHistory()
            reloadTotalRuleCount()
        }
        .onReceive(model.$rules) { _ in reloadTotalRuleCount() }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            BrandMark(size: 38)
            VStack(alignment: .leading, spacing: 6) {
                Text("Caipora")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(Color.primary)
                if AppModel.usesIsolatedDataDirectory {
                    Text("Test Profile").font(.caption).foregroundStyle(.secondary)
                }
                StatusBadge(active: !model.paused)
            }
            Spacer(minLength: 0)
        }
    }

    private func reloadTotalRuleCount() {
        totalRuleCount = model.db.withLock { db in (try? db.countRules()) ?? 0 }
    }

    private var watchingBinding: Binding<Bool> {
        Binding(get: { !model.paused }, set: { enabled in
            if enabled == model.paused {
                model.togglePaused()
            }
        })
    }

    private func folderBinding(_ folder: WatchedFolder) -> Binding<Bool> {
        Binding(
            get: {
                model.folders.first { $0.id == folder.id }?.enabled ?? folder.enabled
            },
            set: { model.toggleFolder(folder, enabled: $0) }
        )
    }
}

/// A big number over a small label, used for the quick panel's overview row.
private struct QuickCount: View {
    let value: Int
    let label: String

    var body: some View {
        VStack(spacing: 2) {
            Text("\(value)")
                .font(.title2.weight(.bold))
                .foregroundStyle(Color.primary)
            Text(localized(label))
                .font(.subheadline)
                .foregroundStyle(Color.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

/// What keeps Caipora from working, with a way to fix each. Hidden when
/// everything is fine.
private struct HealthIssuesCard: View {
    @ObservedObject var health: HealthMonitor
    let onOpenMainWindow: () -> Void
    let onShowActivity: () -> Void

    var body: some View {
        if !health.issues.isEmpty {
            GlassCard {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(health.issues) { issue in
                        row(issue)
                        if issue.id != health.issues.last?.id {
                            Divider().overlay(CaiporaTheme.divider).padding(.leading, 36)
                        }
                    }
                }
            }
        }
    }

    private func row(_ issue: HealthIssue) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: issue.needsAttention ? "exclamationmark.triangle.fill" : "clock.arrow.circlepath")
                .foregroundStyle(issue.needsAttention ? Color.yellow : Color.secondary)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 6) {
                Text(issue.message())
                    .font(.callout)
                    .foregroundStyle(Color.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                action(for: issue)
                    .controlSize(.small)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
    }

    @ViewBuilder
    private func action(for issue: HealthIssue) -> some View {
        switch issue.kind {
        case .missingFolder:
            Button("Open Caipora", action: onOpenMainWindow)
        case .noFullDiskAccess:
            Button("Open Full Disk Access Settings…") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                    NSWorkspace.shared.open(url)
                }
            }
        case .recentFailures:
            Button("Show in Activity", action: onShowActivity)
        case .wasNotRunning:
            HStack(spacing: 8) {
                Button("Show in Activity", action: onShowActivity)
                Button("Dismiss") { health.dismissDowntime() }
            }
        }
    }
}

/// While automatic rules spend more than a few seconds on one file (a large
/// upload or conversion), says which: other files wait behind it.
private struct BusyItemRow: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            if let busy = model.watcherBusyItem, context.date.timeIntervalSince(busy.since) >= 3 {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Working on \((busy.path as NSString).lastPathComponent) for \(Int(context.date.timeIntervalSince(busy.since))) s; other files wait until it's done.")
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                .padding(.horizontal, 4)
            }
        }
    }
}
