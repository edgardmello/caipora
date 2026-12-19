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
import CaiporaCore

/// Activity: what the rules did (Action History, kept in the database and
/// undoable) and what the watcher saw this session (Event Log).
enum ActivityTab: String, CaseIterable, Identifiable {
    case eventLog, actionHistory
    var id: String { rawValue }
    var label: String { self == .eventLog ? "Event Log" : "Action History" }
}

/// Action History / Event Log switch, shared by both activity views.
struct ActivityTabPicker: View {
    @AppStorage("activityTab") private var tabRaw = ActivityTab.actionHistory.rawValue

    var body: some View {
        Picker("View", selection: $tabRaw) {
            ForEach(ActivityTab.allCases) { Text($0.label).tag($0.rawValue) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }
}

struct HistoryView: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("activityTab") private var tabRaw = ActivityTab.actionHistory.rawValue
    @State private var historySearchText = ""
    @State private var isConfirmingClearHistory = false
    @State private var searchTask: Task<Void, Never>?

    private var tab: ActivityTab { ActivityTab(rawValue: tabRaw) ?? .actionHistory }

    private var batches: [(id: String, entries: [HistoryEntry])] {
        let grouped = Dictionary(grouping: model.history, by: \.batchId)
        return grouped
            .map { (id: $0.key, entries: $0.value) }
            .sorted { ($0.entries.first?.createdAt ?? "") > ($1.entries.first?.createdAt ?? "") }
    }

    private var explanationBinding: Binding<FileExplanation?> {
        Binding(get: { model.fileExplanation }, set: { model.fileExplanation = $0 })
    }

    private func chooseFileToExplain() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = "Choose a file in a watched folder to see why its rules did or didn't run"
        panel.prompt = "Explain"
        if let folder = model.folders.first(where: { $0.id == model.historyFolderFilterId }) ?? model.folders.first {
            panel.directoryURL = URL(fileURLWithPath: folder.path)
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.explainFile(url.path)
    }

    var body: some View {
        VStack(spacing: 0) {
            ViewHeader(title: "Activity", subtitle: subtitle, systemImage: "clock.arrow.circlepath") {
                ActivityTabPicker()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            Divider()

            switch tab {
            case .eventLog:
                EventLogView()
            case .actionHistory:
                actionHistory
            }
        }
        .onAppear {
            historySearchText = model.historySearch
            model.reloadHistory()
        }
        .sheet(item: explanationBinding) { explanation in
            FileExplanationView(explanation: explanation, onClose: { model.fileExplanation = nil })
        }
        .confirmationDialog("Clear Action History?", isPresented: $isConfirmingClearHistory, titleVisibility: .visible) {
            Button("Clear \(model.historyTotalCount) Recorded Action\(model.historyTotalCount == 1 ? "" : "s")", role: .destructive) {
                try? model.db.clearHistory()
                model.reloadHistory()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Every recorded action in every folder is removed, and none of them can be undone from Caipora afterwards. Your files are not changed.")
        }
    }

    private var subtitle: String {
        if tab == .eventLog { return "What the watcher saw and what your rules did, since Caipora opened" }
        let count = model.historyTotalCount
        let noun = "recorded action\(count == 1 ? "" : "s")"
        return model.historySearch.isEmpty ? "\(count) \(noun)" : "\(count) \(noun) match “\(model.historySearch)”"
    }

    // MARK: - Action History

    private var actionHistory: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                FilterField(prompt: "Filter by rule, file or action", text: $historySearchText)
                folderFilter
                Menu {
                    Button("Explain a File…") { chooseFileToExplain() }
                        .help("Pick a file to see why each rule did or didn't act on it")
                    Divider()
                    Button("Clear History…", role: .destructive) { isConfirmingClearHistory = true }
                        .disabled(model.historyTotalCount == 0)
                } label: {
                    Label("Activity Actions", systemImage: "ellipsis.circle")
                }
                .labelStyle(.iconOnly)

                if model.isLoadingHistory || model.isExplainingFile {
                    ProgressView().controlSize(.small)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)

            if batches.isEmpty {
                emptyState
            } else {
                historyList
            }
        }
        .frame(minWidth: 460)
        .onChange(of: historySearchText) { _, text in
            // The history lives in the database, so wait for a pause in typing.
            searchTask?.cancel()
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            searchTask = Task {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                model.setHistorySearch(trimmed)
            }
        }
    }

    private var historyList: some View {
        List {
            ForEach(batches, id: \.id) { batch in
                Section {
                    ForEach(batch.entries, id: \.id) { entry in
                        HistoryRow(entry: entry)
                            .onAppear { model.loadMoreHistoryIfNeeded(currentEntry: entry) }
                    }
                } header: {
                    HStack {
                        Text(relativeLabel(batch.entries.first?.createdAt))
                        // A single entry has its own Undo in the row.
                        if undoableCount(batch.entries) > 1 {
                            Spacer()
                            Button("Undo Batch (\(undoableCount(batch.entries)))") {
                                model.undoBatch(batch.id)
                            }
                            .controlSize(.small)
                        }
                    }
                }
            }

            if model.hasMoreHistory {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .onAppear { model.loadMoreHistoryIfNeeded() }
            }
        }
        .listStyle(.inset)
        .textSelection(.enabled)
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label(
                model.historySearch.isEmpty && model.historyFolderFilterId == nil
                    ? "No activity yet" : "No actions match the filter",
                systemImage: "clock.arrow.circlepath"
            )
        } description: {
            Text("Actions performed by your rules will appear here.")
        }
    }

    // MARK: - Shared toolbar pieces

    private var folderFilter: some View {
        Picker("Directory", selection: Binding(
            get: { model.historyFolderFilterId ?? "" },
            set: { model.setHistoryFolderFilter($0.isEmpty ? nil : $0) }
        )) {
            Text("All directories").tag("")
            ForEach(model.folders, id: \.id) { folder in
                Text((folder.path as NSString).lastPathComponent).tag(folder.id)
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .frame(maxWidth: 220, alignment: .leading)
    }

    /// Number of still-applied, reversible entries in a batch — drives whether
    /// the per-batch undo button is shown and its count.
    private func undoableCount(_ entries: [HistoryEntry]) -> Int {
        entries.filter { $0.status == .applied && $0.reversible }.count
    }

    private func relativeLabel(_ iso: String?) -> String {
        guard let iso, let localized = HistoryTimestampFormatter.localized(iso) else {
            return "Earlier"
        }
        return localized
    }
}

private struct HistoryRow: View {
    @EnvironmentObject var model: AppModel
    let entry: HistoryEntry

    /// Where the file is now, or where it was when nothing moved it.
    private var currentPath: String {
        entry.resultPath.isEmpty ? entry.originalPath : entry.resultPath
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.subheadline)
                .foregroundStyle(statusColor)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 2) {
                Text("\(entry.ruleName) · \(label)")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(Color.primary)
                if entry.resultPath.isEmpty || entry.resultPath == entry.originalPath {
                    Text(entry.originalPath)
                        .font(.caption)
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                } else {
                    Text("\(entry.originalPath) → \(entry.resultPath)")
                        .font(.caption)
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if let message = entry.message, !message.isEmpty {
                    Text(message)
                        .font(.system(.caption, design: entry.actionKind == .runScript ? .monospaced : .default))
                        .foregroundStyle(entry.status == .applied ? Color.secondary : statusColor)
                        .lineLimit(4)
                }
            }

            Spacer(minLength: 8)

            if entry.status == .undone {
                statusBadge
            } else if entry.status == .applied && entry.reversible {
                Button("Undo") { model.undo(entry) }
                    .controlSize(.small)
            } else {
                statusBadge
            }
        }
        .padding(.vertical, 2)
        .help(currentPath)
        .contextMenu {
            if entry.status == .applied && entry.reversible {
                Button("Undo") { model.undo(entry) }
            }
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: currentPath)])
            }
            Button("Copy Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(currentPath, forType: .string)
            }
        }
    }

    private var label: String {
        entry.actionKind.label
    }

    private var statusBadge: some View {
        Text(statusLabel)
            .font(.caption.weight(.medium))
            .foregroundStyle(statusColor)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(statusColor.opacity(0.12)))
    }

    private var statusLabel: String {
        switch entry.status {
        case .applied: return "Applied"
        case .undone: return "Undone"
        case .failed: return "Failed"
        case .skipped: return "Skipped"
        case .needsConfirmation: return "Needs confirmation"
        }
    }

    private var statusColor: Color {
        switch entry.status {
        case .applied: return CaiporaTheme.accent
        case .undone, .skipped: return Color.secondary
        case .failed: return CaiporaTheme.danger
        case .needsConfirmation: return .orange
        }
    }

    private var icon: String {
        entry.actionKind.iconSystemName
    }
}
