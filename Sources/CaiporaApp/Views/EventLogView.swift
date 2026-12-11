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

/// Everything the watcher noticed this session and what the rules made of
/// it — including files no rule matched, which Action History never shows.
struct EventLogView: View {
    @EnvironmentObject var model: AppModel
    @State private var searchText = ""
    @State private var filter: Filter = .all
    @State private var isConfirmingClear = false

    enum Filter: String, CaseIterable, Identifiable {
        case all, matches, noMatch, errors
        var id: String { rawValue }
        var label: String {
            switch self {
            case .all: return "All Events"
            case .matches: return "Rules Matched"
            case .noMatch: return "No Rule Matched"
            case .errors: return "Problems"
            }
        }

        func includes(_ event: LoggedEvent) -> Bool {
            switch self {
            case .all: return true
            case .matches: return event.kind == .rulesMatched || event.kind == .runNow
            case .noMatch: return event.kind == .noRuleMatched
            case .errors: return event.isError
            }
        }
    }

    private var events: [LoggedEvent] {
        _ = model.eventLogRevision
        let words = searchText.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        return model.eventLog.entries().filter { event in
            guard filter.includes(event) else { return false }
            let haystack = ([event.kind.label, event.message, event.path ?? ""] + event.ruleNames).joined(separator: " ")
            return words.allSatisfy { haystack.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }

    var body: some View {
        let events = self.events
        Group {
            if events.isEmpty {
                emptyState
            } else {
                List(events) { event in
                    EventRow(event: event)
                }
                .listStyle(.plain)
                .textSelection(.enabled)
            }
        }
        .frame(minWidth: 460)
        .safeAreaInset(edge: .bottom) {
            Text("Shows the last \(model.eventLog.capacity.formatted()) events since Caipora opened. Nothing here is saved to disk.")
                .font(.caption)
                .foregroundStyle(Color.secondary)
                .padding(.vertical, 6)
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                ActivityTabPicker()

                Picker("Show", selection: $filter) {
                    ForEach(Filter.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()

                Menu {
                    Button("Clear Event Log…", role: .destructive) { isConfirmingClear = true }
                } label: {
                    Label("Event Log Actions", systemImage: "ellipsis.circle")
                }
                .help("Clear Event Log")
                .disabled(model.eventLog.entries().isEmpty)
            }
        }
        .searchable(
            text: $searchText,
            placement: .toolbar,
            prompt: "Filter by file, rule or message"
        )
        .confirmationDialog("Clear the event log?", isPresented: $isConfirmingClear, titleVisibility: .visible) {
            Button("Clear Event Log", role: .destructive) { model.eventLog.clear() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The events seen since Caipora opened are removed from this list. Action History and undo are not affected.")
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label(
                model.eventLog.entries().isEmpty ? "No events since Caipora opened" : "No events match the filter",
                systemImage: "waveform.path.ecg"
            )
        } description: {
            Text(model.paused
                 ? "Watching is paused. Resume it, or use Run Now, to see events here."
                 : "Files the watcher sees, and what your rules do with them, appear here as they happen.")
        }
    }
}

private struct EventRow: View {
    let event: LoggedEvent

    private var tint: Color {
        if event.isError { return .orange }
        switch event.kind {
        case .rulesMatched, .runNow: return CaiporaTheme.accent
        default: return Color.secondary
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: event.kind.iconSystemName)
                .font(.subheadline)
                .foregroundStyle(tint)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(localized(event.kind.label))
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(Color.primary)
                    if let path = event.path {
                        Text((path as NSString).lastPathComponent)
                            .font(.callout)
                            .foregroundStyle(Color.primary)
                            .lineLimit(1)
                    }
                }
                Text(event.message)
                    .font(.subheadline)
                    .foregroundStyle(event.isError ? Color.orange : Color.secondary)
                    .lineLimit(3)
                if let path = event.path {
                    Text(path)
                        .font(.caption)
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer(minLength: 8)

            Text(event.date.formatted(date: .omitted, time: .standard))
                .font(.caption.monospacedDigit())
                .foregroundStyle(Color.secondary)
        }
        .padding(.vertical, 2)
        .contextMenu {
            if let path = event.path {
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                }
                Button("Copy Path") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(path, forType: .string)
                }
            }
        }
    }
}
