#if os(macOS)
import AppKit
import SpielPasswordsCore
import SwiftUI

extension SearchScope {
    var title: String {
        switch self {
        case .allFields: "All Fields"
        case .accountName: "Account Name"
        case .websiteURL: "Website URL"
        case .userName: "User Name"
        case .password: "Password"
        case .info: "Info"
        case .notes: "Notes"
        }
    }
}

/// The unlocked window: a searchable, sectioned list on the left and the selected record
/// on the right. Searching, sorting, and sectioning are the core's (`Vault.search`,
/// `[Record].sections()`); this view only shows them. The query, scope, selection, and open
/// edit live in `DatabaseSession`, so that locking can keep the edit as a pending edit.
struct RecordBrowserView: View {
    @Bindable var session: DatabaseSession
    let vault: Vault

    @FocusState private var isSearchFocused: Bool
    @Environment(\.openURL) private var openURL
    /// The last `revealSelectionRequest` this view acted on. The view is made anew on each
    /// unlock, so a request made just before it appears is still seen (`onAppear`).
    @State private var revealHandled = 0
    /// True while records dragged from a window are over this one's list.
    @State private var isDropTargeted = false
    /// Always `.all`: the sidebar is never hidden (`onChange` below puts it back).
    @State private var columnVisibility = NavigationSplitViewVisibility.all

    var body: some View {
        let results = session.results
        NavigationSplitView(columnVisibility: $columnVisibility) {
            // The list is always the column's root, with zero rows when nothing is shown,
            // so the search field keeps its identity, and with it keyboard focus, while typing
            // runs the count to zero and back. The empty message is an overlay on the list,
            // not a replacement for it. Dimmed while a record is being edited, as well as
            // disabled.
            recordList(results)
                .opacity(session.isEditing ? 0.5 : 1)
                .overlay { emptyState(results) }
                .animation(.easeInOut(duration: 0.15), value: session.isEditing)
                // Records dragged from another window land here. A plain drop copies them in;
                // a drop with ⌘ held (checked as it lands) moves them. Whether the drop is
                // allowed is decided by `AppState.receive`, which refuses the same window,
                // a locked source, and a target that is locked, read-only, editing, or
                // showing a dialog.
                .dropDestination(for: RecordTransfer.self) { items, _ in
                    guard let transfer = items.first else { return false }
                    return session.receive(
                        transfer, move: NSEvent.modifierFlags.contains(.command))
                } isTargeted: { isDropTargeted = $0 }
                .overlay {
                    if isDropTargeted && session.canInsertCopies {
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(Color.accentColor, lineWidth: 3)
                            .padding(2)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                // New Record at the bottom of the column, as in Preview, where rows fade out
                // under it (the system's scroll edge effect). Off whenever the New Record menu
                // command is.
                .safeAreaBar(edge: .bottom, spacing: 0) { newRecordBar }
                // The record count, in the list's top inset, so it sits right under the search
                // field and above the first section header, and rows fade out under it.
                .safeAreaBar(edge: .top, spacing: 0) { countCaption }
                // The system's sidebar search field, as in Messages. It cannot be disabled on its
                // own (`disabled` on it or on the column leaves it live, and on the whole split
                // view it would also disable the edit pane), so it stays usable while a record
                // is edited. That is safe: the open edit stays on screen if the search filters
                // it out, and the list under it is disabled.
                .searchable(text: $session.query, placement: .sidebar, prompt: "Search")
                .searchFocused($isSearchFocused)
                // At the sidebar's trailing edge, as Messages' filter button.
                .toolbar {
                    ToolbarSpacer(.flexible)
                    ToolbarItem { searchScopeMenu }
                }
            .navigationSplitViewColumnWidth(min: 260, ideal: 320, max: 460)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            Group {
                // An open edit stays on screen even if a search filters its record out of the
                // list, so nothing typed disappears; Done or Cancel closes it. Otherwise only a
                // record still in the list counts as selected, so the pane never shows a record
                // the list has filtered away, except the one Done just saved (`retainedRecordID`).
                if let open = session.editingDraft {
                    RecordEditView(
                        draft: draftBinding(fallback: open), session: session,
                        // Escape belongs to the search field while it has focus.
                        cancelShortcutEnabled: !isSearchFocused
                    )
                    .id(open.id)
                } else if let record = session.selectedRecord {
                    RecordDetailView(record: record, session: session)
                } else if session.selectedRecords.count > 1 {
                    // Nothing scrolls under the title bar here or in the empty pane below, so
                    // the system would draw a separator line under the title that never goes
                    // away (the scroll views of the other panes show it only once their
                    // content has scrolled under the bar, as in Messages).
                    RecordsSelectedView(
                        count: session.selectedRecords.count, focused: session.focusedRecord,
                        session: session)
                    .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
                } else {
                    Text("No record selected")
                        .foregroundStyle(.secondaryText)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
                }
            }
            // The notices sit in the detail pane only: on macOS 26 the sidebar floats and
            // ignores the window's insets, so a window-wide banner would cover the search field.
            .safeAreaInset(edge: .top, spacing: 0) {
                FileNoticeBanners(session: session)
            }
        }
        // Dragging the divider all the way left collapses the sidebar and writes that here;
        // a constant `.all` binding does not bring it back, a state that is reset does.
        .onChange(of: columnVisibility) { if columnVisibility != .all { columnVisibility = .all } }
        .onChange(of: session.searchFocusRequest) { isSearchFocused = true }
        // Starting an edit takes focus out of the search field, so Escape cancels the edit
        // rather than being left to the field.
        .onChange(of: session.isEditing) { if session.isEditing { isSearchFocused = false } }
        .alert(
            deletionTitle(session.pendingDeletion ?? []),
            isPresented: Binding(
                get: { session.pendingDeletion != nil },
                set: { if !$0 { session.pendingDeletion = nil } }),
            presenting: session.pendingDeletion
        ) { records in
            // Cancel is the default button, so Return never deletes.
            Button("Cancel", role: .cancel) { session.pendingDeletion = nil }
                .keyboardShortcut(.defaultAction)
            Button("Delete", role: .destructive) { session.confirmDelete(records) }
        } message: { _ in
            Text("This cannot be undone.")
        }
    }

    private func deletionTitle(_ records: [Record]) -> String {
        if records.count > 1 { return "Delete \(records.count) records?" }
        guard let name = records.first?.accountName, !name.isEmpty else {
            return "Delete this record?"
        }
        return "Delete “\(name)”?"
    }

    /// The edit pane's binding to the open draft. Not `Binding($session.editingDraft)`: that
    /// force-unwraps on every read, and when Done or Cancel closes the draft, the focused
    /// text field still reads and writes once while it resigns, which crashed the app.
    /// Here a read after closing returns the last draft, and a write after closing is
    /// dropped, so a closed draft can never be reopened by a late write.
    private func draftBinding(fallback: RecordDraft) -> Binding<RecordDraft> {
        Binding(
            get: { session.editingDraft ?? fallback },
            set: { newValue in
                guard session.editingDraft?.id == newValue.id else { return }
                session.editingDraft = newValue
            })
    }

    /// Centred over the empty list. It takes no clicks, so the list stays what it is.
    @ViewBuilder
    private func emptyState(_ results: [Record]) -> some View {
        if vault.database.records.isEmpty {
            ContentUnavailableView(
                "No records yet", systemImage: "tray",
                description: Text("Records you add will appear here."))
                .allowsHitTesting(false)
        } else if results.isEmpty {
            ContentUnavailableView(
                "No matches", systemImage: "magnifyingglass",
                description: Text("Nothing matches your search."))
                .allowsHitTesting(false)
        }
    }

    /// "280 records" (or "3 matches", and "· Read-only"), small and secondary, under the
    /// search field. Dimmed while a record is being edited, like the list.
    private var countCaption: some View {
        Text(session.countText)
            .font(.caption)
            .foregroundStyle(.secondaryText)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
            .opacity(session.isEditing ? 0.5 : 1)
    }

    /// The + button under the list.
    private var newRecordBar: some View {
        HStack(spacing: 0) {
            Button { session.beginNewRecord() } label: {
                Image(systemName: "plus")
                    .fontWeight(.medium)
                    .frame(width: 24, height: 24)
                    .contentShape(.rect)
            }
            .buttonStyle(.borderless)
            .help("New Record")
            .accessibilityLabel("New Record")
            .disabled(!session.canBeginNewRecord)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    /// The field the search looks in, as the filter button of Messages' sidebar. The icon is
    /// filled when the choice is not All Fields.
    private var searchScopeMenu: some View {
        Menu {
            Picker("Search In", selection: $session.scope) {
                ForEach(SearchScope.allCases, id: \.self) { Text($0.title) }
            }
            .pickerStyle(.inline)
        } label: {
            Image(
                systemName: session.scope == .allFields
                    ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill")
        }
        .menuIndicator(.hidden)
        .help("Search In")
        .accessibilityLabel("Search In")
        .disabled(session.isEditing)
    }

    private func recordList(_ records: [Record]) -> some View {
        ScrollViewReader { proxy in
            List(selection: $session.selection) {
                ForEach(records.sections()) { section in
                    Section(section.letter) {
                        ForEach(section.records) { record in
                            RecordRow(
                                record: record,
                                isDuplicate: session.duplicateIDs.contains(record.id),
                                isSelected: session.selection.contains(record.id))
                            // The ids of the selection when this row is in it, else this
                            // row's; never the records themselves.
                            .draggable(session.dragPayload(for: record.id))
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            // While a record is being edited the list does nothing, and shows it.
            .disabled(session.isEditing)
            .contextMenu(forSelectionType: Record.ID.self) { ids in
                recordMenu(ids, in: records)
            }
            // Only for selections the app makes; a click on a row never scrolls.
            .onChange(of: session.revealSelectionRequest) { revealSelection(proxy) }
            .onAppear { revealSelection(proxy) }
        }
    }

    /// The right-click menu of a row; `ids` are the rows it was opened on (the whole
    /// selection when the clicked row is in it). Nothing while editing. For several rows,
    /// only Delete N Records…. For one row, Edit, Delete…, and the website items. Edit and
    /// Delete… select the rows first, then do what their menu commands do. Dividers sit
    /// only between groups that have items.
    @ViewBuilder
    private func recordMenu(_ ids: Set<Record.ID>, in records: [Record]) -> some View {
        let clicked = records.filter { ids.contains($0.id) }
        if !session.isEditing, clicked.count > 1 {
            Button("Delete \(clicked.count) Records…") {
                session.requestDelete(recordIDs: Set(clicked.map(\.id)))
            }
            .disabled(session.isReadOnly)
        } else if !session.isEditing, clicked.count == 1, let record = clicked.first {
            let id = record.id
            Button("Edit") { session.beginEditing(recordID: id) }
                .disabled(session.isReadOnly)
            Button("Delete…") { session.requestDelete(recordIDs: [id]) }
                .disabled(session.isReadOnly)
            let url = record.openableURL
            let hasWebsite = !record.websiteURL.allSatisfy(\.isWhitespace)
            if url != nil || hasWebsite {
                Divider()
                if let url {
                    Button("Open Website") { openURL(url) }
                }
                if hasWebsite {
                    // The same text the detail pane's copy button copies; a URL is no secret.
                    Button("Copy Website URL") {
                        Pasteboard.copy(url?.absoluteString ?? record.websiteURL, concealed: false)
                    }
                }
            }
        }
    }

    /// Scrolls the selected row into view. Deferred one turn, so a list that was just made
    /// or changed has its rows by then.
    private func revealSelection(_ proxy: ScrollViewProxy) {
        guard revealHandled != session.revealSelectionRequest else { return }
        revealHandled = session.revealSelectionRequest
        Task {
            await Task.yield()
            guard let id = session.selectedRecords.first?.id else { return }
            proxy.scrollTo(id, anchor: .center)
        }
    }
}

/// One row of the list. A record whose name another record shares gets a light pink
/// background, as BibDesk shows duplicates, and VoiceOver reads "Duplicate name". A selected
/// row keeps the system highlight alone, so selection stays clear; the detail pane says the
/// name is shared.
private struct RecordRow: View {
    let record: Record
    let isDuplicate: Bool
    let isSelected: Bool

    /// Pink that reads on both the light and the dark sidebar.
    private static let duplicateTint = Color.pink.opacity(0.2)

    /// "<name>, <host>", with the host left out when the record has none.
    private var spokenLabel: String {
        let host = record.displayHost
        return host.isEmpty ? record.accountName : "\(record.accountName), \(host)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(record.accountName)
                .lineLimit(1)
            let host = record.displayHost
            if !host.isEmpty {
                Text(host)
                    .font(.caption)
                    .foregroundStyle(.secondaryText)
                    .lineLimit(1)
            }
        }
        // One element for the row, so VoiceOver does not stop on the name and the host
        // separately.
        .accessibilityElement(children: .combine)
        .accessibilityLabel(spokenLabel)
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        // Drawn inside the row rather than with listRowBackground, which the sidebar list
        // style may ignore; padded out to the row's edges so it reads as a row tint.
        .background {
            if isDuplicate && !isSelected {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Self.duplicateTint)
                    .padding(.horizontal, -8)
                    .padding(.vertical, -2)
            }
        }
        .tag(record.id)
        .accessibilityValue(isDuplicate ? "Duplicate name" : "")
    }
}
#endif
