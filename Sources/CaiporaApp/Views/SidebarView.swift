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

    var body: some View {
        List(selection: $model.sidebarSelection) {
            Section {
                Label("Activity", systemImage: "clock.arrow.circlepath")
                    .tag(SidebarSelection.activity)
            }

            Section("Watched Folders") {
                ForEach(model.folders, id: \.id) { folder in
                    folderRow(folder)
                        .tag(SidebarSelection.folder(folder.id))
                }
                .onMove(perform: moveFolders)

                Button(action: addFolder) {
                    Label("Add Folder…", systemImage: "plus")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
                .help("Add a folder to watch")
            }
        }
        .listStyle(.sidebar)
    }

    /// The full path lives in the tooltip; the row shows the name only.
    /// A folder that isn't watched keeps its place but reads as dimmed,
    /// with an outline icon — the same cue Finder uses for unavailable items.
    @ViewBuilder
    private func folderRow(_ folder: WatchedFolder) -> some View {
        let isSelected = model.sidebarSelection == .folder(folder.id)
        let row = Label(
            (folder.path as NSString).lastPathComponent,
            systemImage: folder.enabled || isSelected ? "folder.fill" : "folder"
        )
        .help(folder.path)
        .contextMenu { folderMenu(folder) }

        if folder.enabled || isSelected {
            row
        } else {
            row.foregroundStyle(.secondary)
        }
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
        Button("Remove", role: .destructive) { model.removeFolder(folder) }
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
