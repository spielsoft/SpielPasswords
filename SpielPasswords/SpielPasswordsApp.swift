import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

@main struct SpielPasswordsApp: App {
#if os(macOS)
    /// The delegate owns the app state, so it exists before Finder can hand over a file,
    /// including when that opens the app.
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        // The scene that opens at launch. It shows while no database is open, and from it
        // the windows of the restored databases are opened.
        Window("SpielPasswords", id: AppState.welcomeWindowID) {
            WelcomeView(appState: delegate.appState)
        }
        .windowResizability(.contentSize)
        .restorationBehavior(.disabled)
        .handlesExternalEvents(matching: [])

        // One window per open database, presenting its session's id. The sessions are made
        // by `AppState` and the windows are restored by it, not by the system.
        WindowGroup("SpielPasswords", for: DatabaseSession.ID.self) { $id in
            DatabaseWindow(appState: delegate.appState, id: id)
        }
        // The content's minimum (720 × 420, `ContentView`) is the window's minimum, and there
        // is no maximum but the screen. Said outright so that nothing derived from the
        // content, as `.contentSize` does for the windows above, can cap the window.
        .windowResizability(.contentMinSize)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        .handlesExternalEvents(matching: [])
        .commands {
            DatabaseCommands(appState: delegate.appState)
        }

        // The About window, in place of the standard panel (`AboutView`).
        Window("About SpielPasswords", id: AboutView.windowID) {
            AboutView()
        }
        .windowResizability(.contentSize)
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(.suppressed)
        .handlesExternalEvents(matching: [])
    }
#else
    /// The delegate owns the app state, so it exists before a scene does and the sessions
    /// outlive every scene.
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        // A single scene configuration serves both the database list and a standalone
        // database. The system supplies nil for an ordinary launch and persists a value
        // passed by Open in New Window, so restoration cannot select the wrong group.
        WindowGroup(
            "SpielPasswords", id: DatabaseSceneView.windowGroupID, for: DatabaseSession.ID.self
        ) { $id in
            Group {
                if id == nil {
                    DatabaseSplitView(appState: delegate.appState)
                        // Files opens belong to a list window, which owns the picker
                        // and URL-opening flow, even when a database window is frontmost.
                        .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
                } else {
                    DatabaseSceneView(appState: delegate.appState, id: $id)
                        .handlesExternalEvents(preferring: [], allowing: [])
                }
            }
            .privacyCover()
        }
    }
#endif
}

#if os(macOS)
/// Receives files opened from Finder and owns the app state.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let appState = AppState()

    /// Database windows are never tabs, so the system's tab items (View → Show Tab Bar,
    /// Show All Tabs, and the Window menu's merge items) have nothing to act on and go.
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls { appState.open(url: url) }
    }

    /// The app stays running with no window, as Mac apps do; the Dock icon or the File menu
    /// brings a window back.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// A click on the Dock icon while no window is visible shows the "no database" window.
    /// With databases open (their windows minimized, say) the system's handling stands.
    func applicationShouldHandleReopen(
        _ sender: NSApplication, hasVisibleWindows flag: Bool
    ) -> Bool {
        guard !flag, appState.sessions.isEmpty else { return true }
        appState.showWelcome()
        return false
    }

    /// Changes that could not be written ask first, one database at a time, so the quit waits
    /// (`.terminateLater`) for the answers. Logging out and shutting down come here too. An
    /// open edit needs no question: the quit locks the databases, which ends it.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        appState.endEdits()
        guard appState.sessions.contains(where: \.hasUnwrittenChanges) else {
            appState.willTerminate()
            return .terminateNow
        }
        appState.confirmQuit { proceed in
            if proceed { self.appState.willTerminate() }
            sender.reply(toApplicationShouldTerminate: proceed)
        }
        return .terminateLater
    }
}

/// File menu: New Database, Open Database, Open Recent, Show Database in Finder, Export.
/// About SpielPasswords opens the About window; the Help menu has one item, a link to the
/// repository. The View menu's sidebar and toolbar items are removed (the sidebar always
/// shows, and the toolbar holds only the search-scope button).
/// Database menu: New Record, Delete Record, Edit, Done, Cancel Edit, Change Master Password,
/// Use Touch ID, Lock (and Add Sample Records in Debug builds). Edit menu: Find. All act on the database
/// of the frontmost window, and are off when none is in front. Lock locks every database.
private struct DatabaseCommands: Commands {
    let appState: AppState

    /// The frontmost database window's session (`ContentView` sets it).
    @FocusedValue(\.databaseSession) private var session
    @Environment(\.openWindow) private var openWindow

    /// Whether the frontmost window's session allows something. False with no session.
    private func allows(_ condition: KeyPath<DatabaseSession, Bool>) -> Bool {
        session?[keyPath: condition] ?? false
    }

    /// ⌘⌫ is also the text shortcut for "delete to the start of the line", and a menu key
    /// equivalent is offered before the focused field sees the key. So when a text field has
    /// focus (the search field is the only one that can while Delete Record is enabled), the
    /// key does its text job and no record is deleted.
    private func deleteRecord() {
        if NSApp.keyWindow?.firstResponder is NSText {
            NSApp.sendAction(
                #selector(NSResponder.deleteToBeginningOfLine(_:)), to: nil, from: nil)
            return
        }
        session?.requestDelete()
    }

    /// True when the list of records, not a text field or anything else, has the keyboard.
    /// The sidebar list is a table view (an outline view) in AppKit; a text field being
    /// edited has a text view as its first responder.
    private var isRecordListFocused: Bool {
        NSApp.keyWindow?.firstResponder is NSTableView
    }

    /// Passes a standard editing action (copy, paste, cut, select all, delete) down the
    /// responder chain, as the menu item it replaces would have.
    private func forward(_ action: String) {
        NSApp.sendAction(Selector(action), to: nil, from: nil)
    }

    /// ⌘C: with the record list focused and records selected, the records go on the app's
    /// record clipboard (never `NSPasteboard`). With a text field focused, or anything
    /// else, it stays the ordinary copy.
    private func copy() {
        if isRecordListFocused, let session, session.canCopyRecords {
            session.copyRecordsToClipboard()
        } else {
            forward("copy:")
        }
    }

    /// ⌘V: with the record list focused, pastes copies of the records on the record
    /// clipboard into this window's database (refused with a beep when it cannot take
    /// them). With a text field focused, or anything else, it stays the ordinary paste.
    private func paste() {
        if isRecordListFocused, let session {
            if !session.pasteRecordsFromClipboard() { NSSound.beep() }
        } else {
            forward("paste:")
        }
    }

    /// Opens the windows the action asked for. The queue is also watched by the windows,
    /// but with none open only this command has an action to open one with.
    private func flush() {
        appState.flush(using: openWindow)
    }

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About SpielPasswords") { openWindow(id: AboutView.windowID) }
        }
        CommandGroup(replacing: .help) {
            Link("SpielPasswords on GitHub", destination: AboutView.sourceCodeURL)
        }
        CommandGroup(replacing: .sidebar) {}
        CommandGroup(replacing: .toolbar) {}
        CommandGroup(replacing: .newItem) {
            Button("New Database…") {
                if let session {
                    session.beginNewDatabase()
                } else {
                    appState.beginNewDatabase()
                    flush()
                }
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
            .disabled(session.map { !$0.canBeginNewDatabase } ?? appState.isCreating)
            Button("Open Database…") {
                appState.openDatabaseFromPanel()
                flush()
            }
            .keyboardShortcut("o", modifiers: .command)
            Menu("Open Recent") {
                ForEach(appState.recents) { recent in
                    Button(appState.menuTitle(for: recent)) {
                        appState.openRecent(recent)
                        flush()
                    }
                }
                Divider()
                Button("Clear Menu") { appState.clearRecents() }
            }
            .disabled(appState.recents.isEmpty)
            Divider()
            Button("Show Database in Finder") { session?.showDatabaseInFinder() }
                .disabled(session == nil)
            Divider()
            Button("Export…") { session?.beginExport() }
                .disabled(!allows(\.canExportOrChangePassword))
        }
        CommandMenu("Database") {
            Button("New Record") { session?.beginNewRecord() }
                .keyboardShortcut("n", modifiers: .command)
                .disabled(!allows(\.canBeginNewRecord))
            Button((session?.selectedRecords.count ?? 0) > 1
                ? "Delete \(session?.selectedRecords.count ?? 0) Records" : "Delete Record"
            ) { deleteRecord() }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(!allows(\.canDeleteRecord))
            Divider()
            Button("Edit") { session?.beginEditing() }
                .keyboardShortcut("e", modifiers: .command)
                .disabled(!allows(\.canBeginEditing))
            // ⌘Return (Done) is on the edit pane's button. Undo and Redo are the Edit menu's.
            Button("Done") { session?.finishEditing() }
                .keyboardShortcut("s", modifiers: .command)
                .disabled(!allows(\.isEditing))
            Button("Cancel Edit") { session?.cancelEditing() }
                .keyboardShortcut(".", modifiers: .command)
                .disabled(!allows(\.isEditing))
            Divider()
            Button("Change Master Password…") { session?.beginChangePassword() }
                .disabled(!allows(\.canChangePassword))
            if session?.offersTouchID ?? TouchIDKeyStore.isEntitled {
                Toggle(
                    "Use Touch ID",
                    isOn: Binding(
                        get: { session?.isTouchIDEnabled ?? false },
                        set: { session?.setTouchID(enabled: $0) })
                )
                .disabled(!allows(\.canToggleTouchID))
            }
            Divider()
            // Not the frontmost database only: Lock locks them all (`DESIGN.md` → Unlock and lock).
            Button(appState.sessions.count > 1 ? "Lock All Databases" : "Lock") {
                appState.lockAllAfterAsking()
            }
            .keyboardShortcut("l", modifiers: .command)
            .disabled(!appState.isAnyUnlocked)
            #if DEBUG
            Divider()
            Button("Add Sample Records") { session?.addSampleRecords() }
                .disabled(!allows(\.canAddSampleRecords))
            #endif
        }
        // Cut, Copy, Paste, Delete, and Select All are the standard items again, but Copy and
        // Paste first offer the keystroke to the record list (see `copy()` and `paste()`);
        // the rest go straight down the responder chain, so they are on whenever the focused
        // field can take them (a menu command cannot ask the field).
        CommandGroup(replacing: .pasteboard) {
            Button("Cut") { forward("cut:") }
                .keyboardShortcut("x", modifiers: .command)
            Button("Copy") { copy() }
                .keyboardShortcut("c", modifiers: .command)
            Button("Paste") { paste() }
                .keyboardShortcut("v", modifiers: .command)
            Button("Delete") { forward("delete:") }
            Button("Select All") { forward("selectAll:") }
                .keyboardShortcut("a", modifiers: .command)
        }
        CommandGroup(after: .textEditing) {
            Button("Find") { session?.requestSearchFocus() }
                .keyboardShortcut("f", modifiers: .command)
                .disabled(session.map { !$0.isUnlocked || $0.isEditing } ?? true)
        }
    }
}
#else
/// Owns the app state.
@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate {
    let appState = AppState()
}
#endif
