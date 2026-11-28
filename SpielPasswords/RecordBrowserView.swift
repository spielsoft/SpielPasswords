#if os(macOS)
import AppKit
#endif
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
/// edit live in `DatabaseSession`, so that locking can end the edit.
///
/// This is the two-column layout of a Mac window and of an iPad window for one database. The
/// columns themselves are `RecordListColumn` and `RecordDetailColumn`, which the iOS main
/// window also uses as the middle and last columns of its three-column split view.
struct RecordBrowserView: View {
    @Bindable var session: DatabaseSession
    let vault: Vault

    @FocusState private var isSearchFocused: Bool
    #if os(macOS)
    /// Always `.all`: the sidebar is never hidden (`onChange` below puts it back).
    @State private var columnVisibility = NavigationSplitViewVisibility.all
    #else
    /// The system's choice; the iOS layout (a stack at compact width) sets it where it needs to.
    @State private var columnVisibility = NavigationSplitViewVisibility.automatic
    /// The column a stack at compact width shows (`compactColumn(_:records:of:)`).
    @State private var compactColumn = NavigationSplitViewColumn.sidebar
    #endif

    var body: some View {
        splitView
        // Dragging the divider all the way left collapses the sidebar and writes that here;
        // a constant `.all` binding does not bring it back, a state that is reset does.
        #if os(macOS)
        .onChange(of: columnVisibility) { if columnVisibility != .all { columnVisibility = .all } }
        #endif
        .searchFocus(of: session, $isSearchFocused)
        .deletionConfirmation(for: session)
    }

    @ViewBuilder
    private var splitView: some View {
        #if os(macOS)
        NavigationSplitView(columnVisibility: $columnVisibility) {
            listColumn
        } detail: {
            detailColumn
        }
        #else
        NavigationSplitView(
            columnVisibility: $columnVisibility, preferredCompactColumn: $compactColumn
        ) {
            listColumn
        } detail: {
            detailColumn
        }
        .compactColumn($compactColumn, records: .sidebar, of: session)
        #endif
    }

    @ViewBuilder
    private var listColumn: some View {
        #if os(macOS)
        RecordListColumn(session: session, vault: vault, isSearchFocused: $isSearchFocused)
            .navigationSplitViewColumnWidth(min: 260, ideal: 320, max: 460)
            .toolbar(removing: .sidebarToggle)
        #else
        RecordListColumn(session: session, vault: vault, isSearchFocused: $isSearchFocused)
            .navigationTitle(session.databaseURL.databaseTitle)
            .navigationSplitViewColumnWidth(min: 260, ideal: 320, max: 460)
        #endif
    }

    @ViewBuilder
    private var detailColumn: some View {
        #if os(macOS)
        // The notices sit in the detail pane only: on macOS 26 the sidebar floats and
        // ignores the window's insets, so a window-wide banner would cover the search field.
        RecordDetailColumn(session: session)
            .fileNoticesAtTop(of: session)
        #else
        RecordDetailColumn(session: session)
            // An edit is left with Done or Cancel, not by going back.
            .navigationBarBackButtonHidden(session.isEditing)
        #endif
    }
}

extension View {
    /// Moves keyboard focus to the search field when the session asks for it (Find), and
    /// takes it out of the field when a record starts being edited, so the keyboard goes to
    /// the edit.
    func searchFocus(of session: DatabaseSession, _ focus: FocusState<Bool>.Binding) -> some View {
        self
            .onChange(of: session.searchFocusRequest) { focus.wrappedValue = true }
            .onChange(of: session.isEditing) { if session.isEditing { focus.wrappedValue = false } }
    }

    /// The confirmation that a Delete Record command or menu item raises
    /// (`DatabaseSession.pendingDeletion`).
    func deletionConfirmation(for session: DatabaseSession) -> some View {
        modifier(DeletionConfirmation(session: session))
    }

    #if os(macOS)
    /// The file notices and the device-unlock offer in the top inset (`FileNoticeBanners`).
    func fileNoticesAtTop(of session: DatabaseSession) -> some View {
        safeAreaInset(edge: .top, spacing: 0) {
            FileNoticeBanners(session: session)
        }
    }
    #endif
}

#if os(iOS)
extension View {
    /// Drives the column a split view shows at compact width, where a stack shows one column
    /// at a time. A row tapped in the list pushes the record by itself, but a New Record has
    /// no row, so the record column is shown whenever `session` has an open edit or a
    /// selected record. Going back from it (the system sets `column` to `records`) leaves
    /// nothing selected, so the row can be tapped again; an edit is not left that way and
    /// the stack stays on it. The columns of a wider split view are not affected.
    func compactColumn(
        _ column: Binding<NavigationSplitViewColumn>, records: NavigationSplitViewColumn,
        of session: DatabaseSession?
    ) -> some View {
        modifier(CompactColumn(column: column, records: records, session: session))
    }
}

private struct CompactColumn: ViewModifier {
    @Binding var column: NavigationSplitViewColumn
    let records: NavigationSplitViewColumn
    let session: DatabaseSession?
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private var showsRecord: Bool {
        guard let session else { return false }
        return session.isEditing || !session.selectedRecords.isEmpty
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: showsRecord, initial: true) { _, shows in
                if shows {
                    column = .detail
                } else if column == .detail {
                    column = records
                }
            }
            .onChange(of: column) { old, new in
                guard old == .detail, new != .detail, let session else { return }
                if session.isEditing {
                    column = .detail
                } else {
                    session.clearSelection()
                }
            }
            .onChange(of: session?.searchFocusRequest) {
                // A compact window can have the records column covered by the detail.
                // Reveal the search field before asking it to take keyboard focus.
                guard horizontalSizeClass == .compact, session?.isEditing == false else { return }
                column = records
            }
    }
}
#endif

private struct DeletionConfirmation: ViewModifier {
    let session: DatabaseSession

    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif

    func body(content: Content) -> some View {
        content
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
                Button("Delete", role: .destructive) {
                    #if os(iOS)
                    // The Mac moves to the record that followed. A stack of columns goes back
                    // to the list instead (`compactColumn(_:records:of:)` follows the
                    // selection); the selection that `confirmDelete` just made is cleared
                    // before the stack sees it.
                    if session.confirmDelete(records), horizontalSizeClass == .compact {
                        session.clearSelection()
                    }
                    #else
                    session.confirmDelete(records)
                    #endif
                }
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
}

/// The record pane: the open edit, the selected record, the stack for several, or the empty
/// state. It carries no notices; the Mac's layout puts them above it, and iOS shows them in
/// the records list.
struct RecordDetailColumn: View {
    let session: DatabaseSession

    var body: some View {
        Group {
            // An open edit stays on screen even if a search filters its record out of the
            // list, so nothing typed disappears; Done or Cancel closes it. Otherwise only a
            // record still in the list counts as selected, so the pane never shows a record
            // the list has filtered away, except the one Done just saved (`retainedRecordID`).
            if let open = session.editingDraft {
                RecordEditView(draft: draftBinding(fallback: open), session: session)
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
                #if os(macOS)
                .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
                #endif
            } else {
                Text("No record selected")
                    .foregroundStyle(.secondaryText)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    #if os(macOS)
                    .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
                    #endif
            }
        }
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
}

/// The records column: the sectioned list with its search field, count, New Record button,
/// drop target, and row menus. On iOS the file notices are the list's first section.
struct RecordListColumn: View {
    @Bindable var session: DatabaseSession
    let vault: Vault
    /// The search field's focus, which the layout shares with the record pane.
    var isSearchFocused: FocusState<Bool>.Binding

    @Environment(\.openURL) private var openURL
    /// The last `revealSelectionRequest` this view acted on. The view is made anew on each
    /// unlock, so a request made just before it appears is still seen (`onAppear`).
    @State private var revealHandled = 0
    /// True while records dragged from a window are over this one's list.
    @State private var isDropTargeted = false

    var body: some View {
        let results = session.results
        // The list is always the column's root, with zero rows when nothing is shown,
        // so the search field keeps its identity, and with it keyboard focus, while typing
        // runs the count to zero and back. The empty message is an overlay on the list,
        // not a replacement for it. Dimmed while a record is being edited, as well as
        // disabled.
        recordList(results)
            .opacity(session.isEditing ? 0.5 : 1)
            .overlay {
                #if os(iOS)
                if !FileNoticeRows.hasNotices(session) { emptyState(results) }
                #else
                emptyState(results)
                #endif
            }
            .animation(.easeInOut(duration: 0.15), value: session.isEditing)
            // Records dragged from another window land here. A plain drop copies them in;
            // a drop with ⌘ held (checked as it lands) moves them. Whether the drop is
            // allowed is decided by `AppState.receive`, which refuses the same window,
            // a locked source, and a target that is locked, read-only, editing, or
            // showing a dialog.
            .dropDestination(for: RecordTransfer.self) { items, _ in
                guard let transfer = items.first else { return false }
                // ⌘ is the Mac's modifier for moving. iOS has no key held during a drop, so
                // a drop there always copies; moving between databases there is a menu
                // action.
                #if os(macOS)
                return session.receive(
                    transfer, move: NSEvent.modifierFlags.contains(.command))
                #else
                return session.receive(transfer, move: false)
                #endif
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
            #if os(macOS)
            // New Record at the bottom of the column, as in Preview, where rows fade out
            // under it (the system's scroll edge effect). Off whenever the New Record menu
            // command is.
            .safeAreaBar(edge: .bottom, spacing: 0) { newRecordBar }
            // The record count, in the list's top inset, so it sits right under the search
            // field and above the first section header, and rows fade out under it.
            .safeAreaBar(edge: .top, spacing: 0) { countCaption }
            #else
            // The count is the subtitle under the title, as in Notes.
            .navigationSubtitle(session.countText)
            #endif
            // The system's sidebar search field, as in Messages. It cannot be disabled on its
            // own (`disabled` on it or on the column leaves it live, and on the whole split
            // view it would also disable the edit pane), so it stays usable while a record
            // is edited. That is safe: the open edit stays on screen if the search filters
            // it out, and the list under it is disabled.
            #if os(iOS)
            .searchable(
                text: $session.query, isPresented: $isSearchPresented,
                placement: .sidebar, prompt: "Search")
            // Presenting search activates the native search interface. Focus alone does
            // not activate a collapsed search field on iOS.
            .onChange(of: session.searchFocusRequest) {
                isSearchPresented = true
                isSearchFocused.wrappedValue = true
            }
            .onChange(of: session.isEditing) {
                if session.isEditing { isSearchPresented = false }
            }
            #else
            .searchable(text: $session.query, placement: .sidebar, prompt: "Search")
            #endif
            .searchFocused(isSearchFocused)
            #if os(macOS)
            // At the sidebar's trailing edge, as Messages' filter button.
            .toolbar {
                ToolbarSpacer(.flexible)
                ToolbarItem { searchScopeMenu }
            }
            #else
            .toolbar { iOSToolbar }
            .sheet(isPresented: $isShowingAbout) { AboutSheet() }
            .sessionFileExporter(for: session)
            #endif
    }

    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var isShowingAbout = false
    @State private var isSearchPresented = false

    /// Delete from a row's swipe or menu: asks first. At compact width the row is not selected,
    /// which would open the record over the list; a wider split view shows it, as the Mac does.
    private func requestDelete(of id: Record.ID) {
        session.requestDelete(recordIDs: [id], selecting: horizontalSizeClass != .compact)
    }

    /// The filter menu and the more menu in the top bar, and New Record. At compact width the
    /// system puts the search field in the bottom bar, and New Record sits there beside it,
    /// as Compose does in Notes; a regular-width column keeps the search field at the top,
    /// and New Record goes in the top bar.
    @ToolbarContentBuilder
    private var iOSToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) { searchScopeMenu }
        ToolbarItem(placement: .topBarTrailing) { moreMenu }
        if horizontalSizeClass == .compact {
            DefaultToolbarItem(kind: .search, placement: .bottomBar)
            ToolbarSpacer(.flexible, placement: .bottomBar)
            ToolbarItem(placement: .bottomBar) { newRecordButton }
        } else {
            ToolbarItem(placement: .primaryAction) { newRecordButton }
        }
    }

    /// The + button; off whenever the New Record menu command is.
    private var newRecordButton: some View {
        Button("New Record", systemImage: "plus") { session.beginNewRecord() }
            .disabled(!session.canBeginNewRecord)
    }
    #endif

    #if os(iOS)
    /// The commands the Mac keeps in its menu bar. Export… and Change Master Password… are
    /// disabled whenever the Mac's menu items are. Paste inserts copies of the records Copy
    /// put aside in another database. Device unlock (Use Face ID, Use Touch ID, or Use
    /// Passcode, as the device has it) is a switch, which is how it is turned off. In debug
    /// builds, Add Sample Records gives a new database something to show. About
    /// SpielPasswords opens a sheet.
    private var moreMenu: some View {
        Menu {
            Button("Export…", systemImage: "square.and.arrow.up") { session.beginExport() }
                .disabled(!session.canExportOrChangePassword)
            Button("Change Master Password…", systemImage: "key") { session.beginChangePassword() }
                .disabled(!session.canChangePassword)
            Button("Paste Records", systemImage: "doc.on.clipboard") {
                session.pasteRecordsFromClipboard()
            }
            .disabled(!session.canPasteRecords)
            if session.offersTouchID {
                Divider()
                Toggle(
                    DeviceUnlock.useTitle,
                    isOn: Binding(
                        get: { session.isTouchIDEnabled },
                        set: { session.setTouchID(enabled: $0) })
                )
                .disabled(!session.canToggleTouchID)
            }
            #if DEBUG
            Divider()
            Button("Add Sample Records") { session.addSampleRecords() }
                .disabled(!session.canAddSampleRecords || session.isEditing)
            #endif
            Divider()
            Button("About SpielPasswords", systemImage: "info.circle") { isShowingAbout = true }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .accessibilityLabel("More")
    }
    #endif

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

    #if os(macOS)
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
    #endif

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
                #if os(iOS)
                // Above the first section, scrolling with the list; the Mac's notices are in
                // the detail pane (`fileNoticesAtTop`).
                FileNoticeRows(session: session)
                // With notices above, the empty list's message follows them as a row, so the
                // two never overlap.
                if FileNoticeRows.hasNotices(session) {
                    Section { emptyState(records) }
                        .listRowBackground(Color.clear)
                }
                #endif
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
                            #if os(iOS)
                            .listRowBackground(
                                RecordRow.listRowBackground(
                                    isDuplicate: session.duplicateIDs.contains(record.id),
                                    isSelected: session.selection.contains(record.id)))
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button("Delete", role: .destructive) {
                                    requestDelete(of: record.id)
                                }
                                .disabled(session.isReadOnly)
                            }
                            #endif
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
            #if os(iOS)
            copyItems(clicked)
            #endif
            Button("Delete \(clicked.count) Records…") {
                session.requestDelete(recordIDs: Set(clicked.map(\.id)))
            }
            .disabled(session.isReadOnly)
        } else if !session.isEditing, clicked.count == 1, let record = clicked.first {
            let id = record.id
            Button("Edit") { session.beginEditing(recordID: id) }
                .disabled(session.isReadOnly)
            #if os(iOS)
            copyItems(clicked)
            Button("Delete", role: .destructive) { requestDelete(of: id) }
                .disabled(session.isReadOnly)
            #else
            Button("Delete…") { session.requestDelete(recordIDs: [id]) }
                .disabled(session.isReadOnly)
            #endif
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

    #if os(iOS)
    /// Copy puts the records the menu was opened on on the app's record clipboard (ids only;
    /// nothing reaches the system pasteboard). Paste inserts copies of what Copy put aside
    /// in another database into this one.
    @ViewBuilder
    private func copyItems(_ clicked: [Record]) -> some View {
        Button(clicked.count > 1 ? "Copy \(clicked.count) Records" : "Copy",
               systemImage: "doc.on.doc") {
            session.copyRecordsToClipboard(recordIDs: clicked.map(\.id))
        }
        Button("Paste Records", systemImage: "doc.on.clipboard") {
            session.pasteRecordsFromClipboard()
        }
        .disabled(!session.canPasteRecords)
    }
    #endif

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
