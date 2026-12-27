#if os(iOS)
import CoreTransferable
import SpielPasswordsCore
import SwiftUI

/// The main window: one split view of three columns, as in Notes. The databases are the
/// sidebar (`DatabaseListView`); the selected database is the middle column, its unlock
/// screen while it is locked and its records once it is unlocked (`DatabaseContentColumn`);
/// the selected record is the last (`RecordDetailColumn`). A stack at compact width shows one
/// column at a time, databases then records then record, and the columns side by side at
/// regular width. Selecting a database shows it; nothing is pushed.
///
/// The presentations of the selected database (its alerts, sheets, and the delete
/// confirmation) belong to this view, not to a column: at compact width a column the stack
/// has covered cannot present anything.
struct DatabaseSplitView: View {
    @Bindable var appState: AppState

    /// The database shown in the columns beside the list.
    @State private var selection: DatabaseSession.ID?
    /// The column a stack at compact width shows (`compactColumn(_:records:of:)`).
    @State private var compactColumn = NavigationSplitViewColumn.sidebar
    /// The records search field's focus, shared by the records column and the record column.
    @FocusState private var isSearchFocused: Bool
    @State private var isImporting = false
    @State private var isShowingNewDatabaseSheet = false
    /// True while the new database is being made (key calibration takes about a second).
    @State private var isCreating = false
    /// The new database waiting for the exporter. Dropped when the exporter is cancelled.
    @State private var newDatabase: AppState.NewDatabase?
    @State private var isExporting = false

    private var selectedSession: DatabaseSession? {
        selection.flatMap { appState.session(id: $0) }
    }

    private var canPresentDatabasePicker: Bool {
        !isCreating && !isImporting && !isShowingNewDatabaseSheet && !exporterIsPresented.wrappedValue
            && !(selectedSession?.isEditing ?? false)
            && (selectedSession?.canBeginNewDatabase ?? true)
            && selectedSession?.pendingDeletion == nil
            && selectedSession?.alert == nil && appState.alert == nil
    }

    private var blocksSessionCommands: Bool {
        isCreating || isImporting || isShowingNewDatabaseSheet || exporterIsPresented.wrappedValue
            || appState.alert != nil
    }

    var body: some View {
        NavigationSplitView(preferredCompactColumn: $compactColumn) {
            DatabaseListView(
                appState: appState, selection: $selection, isCreating: isCreating,
                newDatabase: { isShowingNewDatabaseSheet = true },
                openDatabase: { isImporting = true })
        } content: {
            if let session = selectedSession {
                DatabaseContentColumn(session: session, isSearchFocused: $isSearchFocused)
                    // Another database gets its own password field and scroll position.
                    .id(session.id)
            } else {
                ContentUnavailableView("No Database Selected", systemImage: "lock.doc")
            }
        } detail: {
            if let session = selectedSession, session.isUnlocked {
                RecordDetailColumn(session: session)
                    // An edit is left with Done or Cancel, not by going back.
                    .navigationBarBackButtonHidden(session.isEditing)
                    .id(session.id)
            }
        }
        .compactColumn($compactColumn, records: .content, of: selectedSession)
        // Back from a database's screen to the list leaves nothing selected, so the row can
        // be tapped again.
        .onChange(of: compactColumn) { old, new in
            if old == .content, new == .sidebar { selection = nil }
        }
        .overlay {
            if isCreating {
                ProgressView("Creating database…")
                    .padding(24)
                    .background(.regularMaterial, in: .rect(cornerRadius: 12))
            }
        }
        // Each presentation on a view of its own, so that the alerts do not compete for the
        // one a view can make. They stay in the hierarchy whichever column the stack shows.
        .overlay {
            if let session = selectedSession {
                ZStack {
                    Color.clear.deletionConfirmation(for: session)
                    Color.clear.exportWarning(for: session)
                    Color.clear.databaseSessionPanels(for: session, presentedFromRoot: true)
                }
                .allowsHitTesting(false)
            }
        }
        // The databases a scene shows are only those still in the list: one removed from
        // another window leaves this selection.
        .onChange(of: appState.sessions.map(\.id)) {
            if selection != nil, selectedSession == nil { selection = nil }
        }
        // A lock closes the New Database sheet, which holds a typed password. A database
        // already being made finishes (`create`), and opens locked (`AppState.startCreated`).
        .onChange(of: appState.lockGeneration) { isShowingNewDatabaseSheet = false }
        // The picked file and the file from the Files app are both security scoped;
        // `DatabaseSession` starts access to it before anything reads it.
        .fileImporter(
            isPresented: $isImporting, allowedContentTypes: [DatabaseFileType.utType]
        ) { result in
            switch result {
            case .success(let url): show(url)
            case .failure(let error):
                appState.alert = AppAlert(
                    title: "Could not open the database",
                    message: DatabaseSession.describe(error))
            }
        }
        .onOpenURL { url in
            if url.isFileURL { show(url) }
        }
        .sheet(isPresented: $isShowingNewDatabaseSheet) {
            NewDatabaseSheet { password in create(password: password) }
        }
        // One exporter for both files it writes, from the root: the new database's, and the
        // selected database's copy for Save As… (`DatabaseSession.beginSaveAs()`). Two
        // exporters on one view do not both present, and one on a column does not while
        // another column is in front.
        .fileExporter(
            isPresented: exporterIsPresented, item: exportedFile,
            contentTypes: [DatabaseFileType.utType], defaultFilename: exportedFileName
        ) { result in
            if let session = saveAsPending {
                session.finishSaveAs(result)
            } else {
                finishExport(result)
            }
        } onCancellation: {
            if let session = saveAsPending {
                session.cancelSaveAs()
            } else {
                newDatabase = nil
            }
        }
        // The alerts of the app and of the selected database, from the root, which stays in the
        // hierarchy whichever column the stack shows.
        .alert(item: presentedAlert) { alert in
            SessionAlert.make(alert) { selectedSession?.beginSaveAs() }
        }
        .iosDatabaseKeyboardShortcuts(
            session: selectedSession,
            fileActions:
            IOSDatabaseFileActions(
                isEnabled: canPresentDatabasePicker,
                blocksSessionCommands: blocksSessionCommands,
                newDatabase: { isShowingNewDatabaseSheet = true },
                openDatabase: { isImporting = true }))
    }

    /// The selected database, while its Save As… exporter is up.
    private var saveAsSession: DatabaseSession? {
        selectedSession.flatMap { $0.isShowingSaveAsExporter ? $0 : nil }
    }

    /// The selected database, while a copy of it waits for the exporter, which the system may
    /// take off screen before it reports the result.
    private var saveAsPending: DatabaseSession? {
        selectedSession.flatMap { $0.saveAsFile != nil ? $0 : nil }
    }

    private var exporterIsPresented: Binding<Bool> {
        Binding(
            get: { isExporting || saveAsSession != nil },
            set: { shown in
                guard !shown else { return }
                isExporting = false
                selectedSession?.isShowingSaveAsExporter = false
            })
    }

    private var exportedFile: DatabaseCopyFile? {
        saveAsSession?.saveAsFile ?? newDatabase.map { DatabaseCopyFile(data: $0.data) }
    }

    private var exportedFileName: String {
        let name = saveAsSession.map { DatabaseSession.saveAsName(for: $0.databaseURL) }
            ?? "Passwords"
        return name + "." + DatabaseFileType.filenameExtension
    }

    /// The alert on screen: the selected database's, else the app's. Dismissing clears both.
    private var presentedAlert: Binding<AppAlert?> {
        Binding(
            get: { selectedSession?.alert ?? appState.alert },
            set: { newValue in
                guard newValue == nil else { return }
                selectedSession?.alert = nil
                appState.alert = nil
            })
    }

    // MARK: Actions

    /// Opens the file (`AppState.open(url:)`, which also finds a database already in the
    /// list) and selects it.
    private func show(_ url: URL) {
        if let session = appState.open(url: url) { selection = session.id }
    }

    private func create(password: String) {
        guard !isCreating else { return }
        isCreating = true
        Task {
            defer { isCreating = false }
            do {
                newDatabase = try await appState.makeNewDatabase(password: password)
                isExporting = true
            } catch {
                appState.alert = creationFailure(error)
            }
        }
    }

    /// The exporter has written the file, or failed to.
    private func finishExport(_ result: Result<URL, Error>) {
        let pending = newDatabase
        newDatabase = nil
        do {
            guard let pending else { return }
            let session = try appState.openNewDatabase(pending, at: try result.get())
            selection = session.id
        } catch {
            appState.alert = creationFailure(error)
        }
    }

    private func creationFailure(_ error: Error) -> AppAlert {
        AppAlert(
            title: "Could not create the database", message: DatabaseSession.describe(error))
    }
}

/// The middle column for one database: its unlock screen while it is locked, its records
/// once it is unlocked, with the file notices and the device-unlock offer in its list.
/// Titled with the database's name.
private struct DatabaseContentColumn: View {
    let session: DatabaseSession
    let isSearchFocused: FocusState<Bool>.Binding

    var body: some View {
        Group {
            switch session.state {
            case .locked(let url):
                LockedView(session: session, url: url, showsName: false)  // the title has it
                    .id(session.lockEpoch)  // a fresh, empty password field after every lock
            case .unlocked(_, let vault):
                RecordListColumn(session: session, vault: vault, isSearchFocused: isSearchFocused)
                    .searchFocus(of: session, isSearchFocused)
            }
        }
        .navigationTitle(session.databaseURL.databaseTitle)
    }
}

/// The window for one database, opened from the list's "Open in New Window" on an iPad
/// (`WindowGroup(for: DatabaseSession.ID.self)`). Session ids last for one app launch. The
/// scene remembers its file's URL and database identity so a restored window can find the
/// new session that `AppState` restored from its bookmark, including a file moved while the
/// app was closed. This never opens a file or grants access: a database no longer in the
/// app's list still offers the list instead.
struct DatabaseSceneView: View {
    static let windowGroupID = "database-window"

    let appState: AppState
    @Binding var id: DatabaseSession.ID?

    @State private var showsList = false
    @SceneStorage("databaseSceneFileURL") private var restoredFileURL = ""
    @SceneStorage("databaseSceneDatabaseID") private var restoredDatabaseID = ""
    /// Once a restored URL has found this launch's session, follow its id. A move or Save
    /// As changes the URL before the scene can persist the new path.
    @State private var resolvedSessionID: DatabaseSession.ID?

    private var session: DatabaseSession? {
        if let id, let current = appState.session(id: id) { return current }
        if let resolvedSessionID, let current = appState.session(id: resolvedSessionID) {
            return current
        }
        if !restoredFileURL.isEmpty, let url = URL(string: restoredFileURL), url.isFileURL,
            let current = appState.sessions.first(where: { $0.isFile(url) })
        {
            return current
        }
        guard let databaseID = UUID(uuidString: restoredDatabaseID) else { return nil }
        let matches = appState.sessions.filter { $0.databaseID == databaseID }
        // Opening refuses clones with the same database UUID, but restored bookmarks or
        // placeholder downloads can briefly leave more than one match. Never choose one
        // arbitrarily; the exact URL above can distinguish them, otherwise show the list.
        return matches.count == 1 ? matches[0] : nil
    }

    var body: some View {
        Group {
            if showsList {
                DatabaseSplitView(appState: appState)
            } else if let session {
                ContentView(session: session)
            } else {
                ContentUnavailableView {
                    Label("Database Not Open", systemImage: "lock.doc")
                } description: {
                    Text("This window's database is no longer in the list.")
                } actions: {
                    Button("Show Databases") { showsList = true }
                }
            }
        }
        // Save As and file-presenter move notifications change the session's URL. The
        // restored scene must follow that file, rather than the earlier path.
        .onChange(of: session?.id, initial: true) { _, resolved in
            resolvedSessionID = resolved
            // Update WindowGroup's own data identity too, so Open in New Window for the
            // new session id finds this restored scene instead of making a duplicate.
            if let resolved, id != resolved { id = resolved }
        }
        .onChange(of: session?.databaseURL, initial: true) { _, url in
            if let url { restoredFileURL = url.absoluteString }
        }
        .onChange(of: session?.databaseID, initial: true) { _, databaseID in
            if let databaseID { restoredDatabaseID = databaseID.uuidString }
        }
    }
}
#endif
