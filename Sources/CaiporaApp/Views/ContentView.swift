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

struct ContentView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 400)
        } detail: {
            detail
        }
        .navigationTitle(windowTitle)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                watchingButton
            }
        }
        .alert(localized(model.alertTitle), isPresented: errorBinding) {
            Button("OK") { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
        .alert(
            "Import shared rules?",
            isPresented: sharedImportBinding,
            presenting: model.pendingSharedImport
        ) { pending in
            Button(pending.rules.count == 1 ? String(localized: "Import Rule") : String(localized: "Import \(pending.rules.count) Rules")) { model.confirmSharedImport() }
            Button("Cancel", role: .cancel) { model.pendingSharedImport = nil }
        } message: { pending in
            Text(sharedImportMessage(pending))
        }
        .sheet(isPresented: $model.isShowingRulePalette) {
            RulePaletteView()
                .environmentObject(model)
        }
        .sheet(isPresented: $model.showHazelImportAssistant) {
            HazelImportAssistantView()
                .environmentObject(model)
        }
        .tint(CaiporaTheme.accent)
        // CaiporaTheme.accent is a plain static var, not observable; bumping the
        // identity here forces every descendant to rebuild and re-read it.
        .id(model.accentVersion)
    }

    /// The window title names what's in front of the user — the selected
    /// folder, or Activity — instead of the app name.
    private var windowTitle: String {
        switch model.detailRoute {
        case .history:
            return localized("Activity")
        case .rules:
            if let path = model.folders.first(where: { $0.id == model.selectedFolderId })?.path {
                return (path as NSString).lastPathComponent
            }
            return "Caipora"
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch model.detailRoute {
        case .rules:
            if model.selectedFolderId == nil {
                noFolders
            } else {
                RuleListView()
            }
        case .history:
            HistoryView()
        }
    }

    private var noFolders: some View {
        ContentUnavailableView {
            Label("No folders yet", systemImage: "folder.badge.plus")
        } description: {
            Text("Add a folder to start automating files.")
        } actions: {
            Button("Add Folder…", action: addFolder)
                .buttonStyle(.borderedProminent)
        }
    }

    /// Watching is a single switch for the whole app, so it sits by the
    /// sidebar toggle rather than among the selected folder's actions.
    /// Paused is the state worth noticing, so that's the one that's tinted.
    @ViewBuilder
    private var watchingButton: some View {
        let button = Button {
            model.togglePaused()
        } label: {
            Label(
                localized(model.paused ? "Resume Watching" : "Pause Watching"),
                systemImage: model.paused ? "play.circle.fill" : "pause.circle"
            )
        }
        .help(localized(model.paused ? "Resume Watching" : "Pause Watching"))

        if model.paused {
            button.tint(.orange)
        } else {
            button
        }
    }

    private func addFolder() {
        if let path = FolderPicker.choose() {
            model.addFolder(path: path)
        }
    }

    private var sharedImportBinding: Binding<Bool> {
        Binding(
            get: { model.pendingSharedImport != nil },
            set: { if !$0 { model.pendingSharedImport = nil } }
        )
    }

    private func sharedImportMessage(_ pending: AppModel.SharedRuleImport) -> String {
        let folderName = (pending.folder.path as NSString).lastPathComponent
        var text = "\(pending.rules.map { "“\($0.name)”" }.joined(separator: ", ")) will be added to \(folderName), turned off so you can check them with a Dry Run first."
        if !pending.warnings.isEmpty {
            text += "\n\nThese rules run code, delete files, or send files elsewhere — review them before enabling:\n" + pending.warnings.joined(separator: "\n")
        }
        return text
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { model.errorMessage != nil },
            set: {
                if !$0 {
                    model.errorMessage = nil
                    model.alertTitle = "Error"
                }
            }
        )
    }
}
