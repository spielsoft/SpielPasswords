#if os(iOS)
import SpielPasswordsCore
import SwiftUI
import UIKit

/// The sidebar of the main window: the databases the app remembers, as Notes lists its
/// folders. Selecting one shows it in the columns beside this one (`DatabaseSplitView`),
/// locked until it is unlocked. The sessions belong to `AppState`, so nothing here closes or
/// forgets one except Remove.
struct DatabaseListView: View {
    let appState: AppState
    @Binding var selection: DatabaseSession.ID?
    /// True while the new database is being made (key calibration takes about a second).
    let isCreating: Bool
    let newDatabase: () -> Void
    let openDatabase: () -> Void

    @Environment(\.openWindow) private var openWindow
    @State private var isShowingAbout = false

    var body: some View {
        Group {
            if appState.sessions.isEmpty && appState.unavailableDatabases.isEmpty {
                emptyState
            } else {
                list
            }
        }
        .navigationTitle("Databases")
        .sheet(isPresented: $isShowingAbout) { AboutSheet() }
        .toolbar {
            // About is here as well as in a database's More menu, so it is there before
            // anything is unlocked.
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("About SpielPasswords", systemImage: "info.circle") {
                        isShowingAbout = true
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("More")
            }
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("New Database…", systemImage: "plus", action: newDatabase)
                        .disabled(isCreating)
                    Button("Open Database…", systemImage: "folder", action: openDatabase)
                } label: {
                    Label("Add Database", systemImage: "plus")
                }
            }
        }
    }

    private var list: some View {
        List(selection: $selection) {
            ForEach(appState.sessions) { session in
                DatabaseRow(session: session)
                    .swipeActions {
                        Button("Remove", role: .destructive) { appState.forget(session) }
                    }
                    .contextMenu {
                        if UIApplication.shared.supportsMultipleScenes {
                            Button("Open in New Window", systemImage: "macwindow.badge.plus") {
                                openWindow(id: DatabaseSceneView.windowGroupID, value: session.id)
                            }
                        }
                        Button("Remove", systemImage: "minus.circle", role: .destructive) {
                            appState.forget(session)
                        }
                    }
            }
            ForEach(appState.unavailableDatabases) { database in
                UnavailableDatabaseRow(database: database)
                    // The rows' ids are the selection's type, so without this a tap would
                    // select a database that is not there.
                    .selectionDisabled()
                    .swipeActions {
                        Button("Remove", role: .destructive) { appState.forget(database) }
                    }
                    .contextMenu {
                        Button("Remove", systemImage: "minus.circle", role: .destructive) {
                            appState.forget(database)
                        }
                    }
            }
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("No Databases", systemImage: "lock.doc")
        } description: {
            Text("Create a new password database, or open one you already have.")
        } actions: {
            Button("New Database…", action: newDatabase)
                .buttonStyle(.borderedProminent)
                .disabled(isCreating)
            Button("Open Database…", action: openDatabase)
        }
    }
}

/// A database in the list: its name and whether it is unlocked.
private struct DatabaseRow: View {
    let session: DatabaseSession

    var body: some View {
        HStack {
            Text(session.databaseURL.databaseTitle)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            Image(systemName: session.isUnlocked ? "lock.open.fill" : "lock.fill")
                .foregroundStyle(.secondary)
                .accessibilityLabel(session.isUnlocked ? "Unlocked" : "Locked")
        }
    }
}

/// A remembered database that could not be reached: dimmed, with the reason, and not
/// tappable. It can still be removed.
private struct UnavailableDatabaseRow: View {
    let database: AppState.UnavailableDatabase

    /// The name as the list shows the others: without the extension.
    private var title: String { (database.name as NSString).deletingPathExtension }

    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(title)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(database.reason)
                    .font(.subheadline)
            }
            Spacer()
            Image(systemName: "exclamationmark.triangle")
                .accessibilityHidden(true)
        }
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title), unavailable. \(database.reason).")
    }
}
#endif
