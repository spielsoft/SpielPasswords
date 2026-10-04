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

    private var isSearching: Bool { !session.query.allSatisfy(\.isWhitespace) }

    var body: some View {
        let results = session.results
        NavigationSplitView {
            // The list is always the column's root, with zero rows when nothing is shown,
            // and the search bar is an inset on it, so the list owns the sidebar's safe-area
            // and scroll-edge insets and its rows start right under the search controls.
            // The root never changes with the result count, so the search bar keeps its
            // identity, and with it keyboard focus, while typing runs the count to zero and
            // back. The empty message is an overlay on the list, not a replacement for it.
            // Dimmed while a record is being edited, as well as disabled.
            recordList(results)
                .opacity(session.isEditing ? 0.5 : 1)
                .overlay { emptyState(results) }
                .safeAreaInset(edge: .top, spacing: 0) {
                    searchBar(count: results.count)
                        .opacity(session.isEditing ? 0.5 : 1)
                }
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
                    RecordsSelectedView(
                        count: session.selectedRecords.count, focused: session.focusedRecord,
                        session: session)
                } else {
                    Text("No record selected")
                        .foregroundStyle(.secondaryText)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            // The notices sit in the detail pane only: on macOS 26 the sidebar floats and
            // ignores the window's insets, so a window-wide banner would cover the search field.
            .safeAreaInset(edge: .top, spacing: 0) {
                FileNoticeBanners(session: session)
            }
        }
        .onChange(of: session.searchFocusRequest) { isSearchFocused = true }
        // The disabled search field may keep its focus flag; Escape must still cancel the edit.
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

    /// Centred over the empty list. It takes no clicks, so the list and the search bar
    /// stay what they are.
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

    /// The search field on its own row, with the scope menu and the count below it.
    /// Nothing shares the field's row, so it keeps the full width.
    private func searchBar(count: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("Search", text: $session.query)
                .textFieldStyle(.roundedBorder)
                .focused($isSearchFocused)
                .onExitCommand {
                    // Escape clears the field; with nothing to clear it leaves the field.
                    if session.query.isEmpty { isSearchFocused = false } else { session.query = "" }
                }
            HStack {
                Picker("Search in", selection: $session.scope) {
                    ForEach(SearchScope.allCases, id: \.self) { Text($0.title) }
                }
                .pickerStyle(.menu)
                .fixedSize()
                Spacer(minLength: 8)
                if session.isReadOnly {
                    Image(systemName: "lock.fill")
                        .foregroundStyle(.secondaryText)
                        .help("Read-only: this account cannot change the file")
                        .accessibilityLabel("Read-only")
                }
                Text(countText(count))
                    .font(.caption)
                    .foregroundStyle(.secondaryText)
                    .lineLimit(1)
                    .fixedSize()
            }
            .font(.caption)
            .frame(maxWidth: .infinity)
        }
        .disabled(session.isEditing)
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 6)
        // Opaque, so rows scrolling underneath do not show through; the hairline marks the
        // edge, as in Mail.
        .frame(maxWidth: .infinity)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }

    private func countText(_ count: Int) -> String {
        let noun = isSearching ? (count == 1 ? "match" : "matches") : (count == 1 ? "record" : "records")
        return "\(count) \(noun)"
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
