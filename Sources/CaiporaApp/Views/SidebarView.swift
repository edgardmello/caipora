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
import CaiporaCore

/// What the sidebar selects: the Activity screen, or one watched folder.
/// `AppModel.sidebarSelection` maps it to `detailRoute` + `selectedFolderId`.
enum SidebarSelection: Hashable {
    case activity
    case folder(String)
}

struct SidebarView: View {
    @EnvironmentObject var model: AppModel
    @State private var folderToRemove: WatchedFolder?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    if let icon = AppIcons.appIcon {
                        Image(nsImage: icon).resizable().scaledToFit().frame(width: 32, height: 32)
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Caipora").font(.headline)
                        if AppModel.usesIsolatedDataDirectory {
                            Text("Test Profile").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    StatusBadge(active: !model.paused)
                }

                Toggle("Watching", isOn: Binding(get: { !model.paused }, set: { enabled in
                    if enabled == model.paused { model.togglePaused() }
                }))
                .toggleStyle(.switch)
                .controlSize(.small)
                .help("Rules run automatically on new files")

                HStack {
                    SectionLabel(title: "Watched Folders")
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button(action: addFolder) {
                        Label("Add Folder…", systemImage: "plus").labelStyle(.iconOnly)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Add a folder to watch")
                }
            }
            .padding(14)

            List(selection: $model.sidebarSelection) {
                ForEach(model.folders, id: \.id) { folder in
                    folderRow(folder)
                        .tag(SidebarSelection.folder(folder.id))
                        .listRowInsets(EdgeInsets(top: 3, leading: 10, bottom: 3, trailing: 10))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
                .onMove(perform: moveFolders)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)

            Divider()
            HStack {
                SettingsLink {
                    Label("Settings", systemImage: "gearshape")
                }
                Spacer()
                Button {
                    model.showActivity()
                } label: {
                    Label("Activity", systemImage: "clock.arrow.circlepath")
                }
                .tint(model.sidebarSelection == .activity ? CaiporaTheme.accent : nil)
                .accessibilityAddTraits(model.sidebarSelection == .activity ? .isSelected : [])
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .padding(12)
        }
        .confirmationDialog("Remove watched folder?", isPresented: Binding(
            get: { folderToRemove != nil },
            set: { if !$0 { folderToRemove = nil } }
        ), titleVisibility: .visible, presenting: folderToRemove) { folder in
            Button("Remove Folder", role: .destructive) { model.removeFolder(folder) }
            Button("Cancel", role: .cancel) {}
        } message: { folder in
            Text("Caipora will stop watching \(folder.path) and remove its rules. Files in the folder are kept.")
        }
    }

    private func folderRow(_ folder: WatchedFolder) -> some View {
        let isSelected = model.sidebarSelection == .folder(folder.id)
        let name = URL(fileURLWithPath: folder.path).lastPathComponent
        return HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Button {
                model.sidebarSelection = .folder(folder.id)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: folder.enabled ? "folder.fill" : "folder")
                        .foregroundStyle(folder.enabled ? CaiporaTheme.accent : .secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name).font(.callout.weight(.medium)).lineLimit(1)
                        Text((folder.path as NSString).deletingLastPathComponent)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])

            Toggle("Watch \(name)", isOn: Binding(get: { folder.enabled }, set: {
                model.toggleFolder(folder, enabled: $0)
            }))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)
            .help(folder.enabled ? "Turn Off Watching" : "Turn On Watching")
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .background(isSelected ? CaiporaTheme.accent.opacity(0.13) : CaiporaTheme.surface, in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(isSelected ? CaiporaTheme.accent.opacity(0.5) : CaiporaTheme.surfaceBorder)
                .allowsHitTesting(false)
        }
        .help(folder.path)
        .contextMenu { folderMenu(folder) }
    }

    @ViewBuilder
    private func folderMenu(_ folder: WatchedFolder) -> some View {
        Button("Show in Finder") {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: folder.path)])
        }
        Button(localized(folder.enabled ? "Turn Off Watching" : "Turn On Watching")) {
            model.toggleFolder(folder, enabled: !folder.enabled)
        }
        Divider()
        Button("Change path of folder…") { changeFolder(folder) }
        Button("Remove…", role: .destructive) { folderToRemove = folder }
    }

    private func moveFolders(from source: IndexSet, to destination: Int) {
        var ids = model.folders.map(\.id)
        ids.move(fromOffsets: source, toOffset: destination)
        model.reorderFolders(ids)
    }

    private func addFolder() {
        if let path = FolderPicker.choose() {
            model.addFolder(path: path)
        }
    }

    private func changeFolder(_ folder: WatchedFolder) {
        if let path = FolderPicker.choose(startingAt: folder.path) {
            model.updateFolderPath(folder, path: path)
        }
    }
}
