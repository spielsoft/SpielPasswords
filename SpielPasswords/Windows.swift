import SwiftUI

extension FocusedValues {
    /// The session of the frontmost database window, for the menu commands. Nil when the
    /// frontmost window is not a database window (or there is no window).
    @Entry var databaseSession: DatabaseSession?
}

/// Opens the windows `AppState` has been asked for, whenever the view is up, so a request
/// from Finder or from the menu reaches `openWindow` (an environment action only views have).
private struct WindowOpener: ViewModifier {
    let appState: AppState
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content
            .onChange(of: appState.windowRequests, initial: true) {
                appState.flush(using: openWindow)
            }
    }
}

extension View {
    func opensRequestedWindows(for appState: AppState) -> some View {
        modifier(WindowOpener(appState: appState))
    }
}

// The two windows below are the Mac's: a database window closes itself, answers close requests
// through `CloseGuard`, and shows the welcome window when the last one has gone, and the welcome
// window is built on `AppState`'s launch and New Database state, which iOS does not have.
#if os(macOS)
/// The content of a database window: the session the window was opened for. A window for an
/// id with no session (a nil value, or one left from an earlier launch) has nothing to show
/// and closes itself.
struct DatabaseWindow: View {
    let appState: AppState
    let id: DatabaseSession.ID?

    var body: some View {
        Group {
            if let id, let session = appState.session(id: id) {
                ContentView(session: session)
                    .background(CloseGuard(session: session))
            } else {
                Color.clear
                    .background(WindowReader { window in
                        DispatchQueue.main.async { window?.close() }
                    })
                    .onAppear {
                        if appState.sessions.isEmpty { appState.showWelcome() }
                    }
            }
        }
        .opensRequestedWindows(for: appState)
    }
}

/// The window shown while no database is open: at launch with nothing to restore, and after
/// the last database window closes. It is also the scene that opens at launch, from which the
/// restored windows are opened; it closes itself once a database window is open.
struct WelcomeView: View {
    @Bindable var appState: AppState
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        ContentUnavailableView {
            Label("No Database", systemImage: "lock.doc")
        } description: {
            Text("Create a new password database, or open one you already have.")
        } actions: {
            Button("New Database…") { appState.beginNewDatabase() }
                .buttonStyle(.borderedProminent)
                .disabled(appState.isCreating)
            Button("Open Database…") { appState.openDatabaseFromPanel() }
        }
        // A fixed width and a height that can grow, so larger text sizes are not clipped.
        .frame(width: 420)
        .frame(minHeight: 300)
        .opacity(appState.isLaunching ? 0 : 1)
        .background(WindowReader { $0?.alphaValue = appState.isLaunching ? 0 : 1 })
        .overlay {
            if appState.isCreating {
                ProgressView("Creating database…")
                    .padding(24)
                    .background(.regularMaterial, in: .rect(cornerRadius: 12))
            }
        }
        .sheet(isPresented: $appState.isShowingNewDatabaseSheet) {
            NewDatabaseSheet { password in
                appState.createDatabaseFromWelcome(password: password)
            }
        }
        .alert(item: $appState.alert) { alert in
            Alert(title: Text(alert.title), message: Text(alert.message))
        }
        .opensRequestedWindows(for: appState)
        .onAppear {
            // At launch the windows of the restored databases are being opened, and this
            // one has done its job.
            if appState.isLaunching {
                appState.isLaunching = false
                if !appState.sessions.isEmpty {
                    appState.flush(using: openWindow)
                    dismissWindow(id: AppState.welcomeWindowID)
                }
            }
        }
        // Whatever opened a database while this window was up, it is no longer needed.
        .onChange(of: appState.sessions.isEmpty) { _, isEmpty in
            if !isEmpty { dismissWindow(id: AppState.welcomeWindowID) }
        }
    }
}
#endif
