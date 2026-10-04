import SwiftUI

#if os(macOS)
import SpielPasswordsCore

/// A database window's only view: one screen for each state of its `DatabaseSession`.
struct ContentView: View {
    @Bindable var session: DatabaseSession

    /// What Finder shows for the file: its name, with or without the extension as Finder is set.
    private static func title(for url: URL) -> String {
        FileManager.default.displayName(atPath: url.path)
    }

    /// The database document icon in the title bar's proxy icon. The window showed the generic
    /// document there although Finder and the Dock show this icon for the same file, so the
    /// bundled one is set on the button itself, after `representedURL`.
    private static let documentIcon: NSImage? = Bundle.main
        .url(forResource: "SpielPasswordsDocument", withExtension: "icns")
        .flatMap { NSImage(contentsOf: $0) }

    private static func showDocumentIcon(in window: NSWindow) {
        guard setDocumentIcon(in: window) else { return }
        // AppKit replaces the button, and with it the icon, as the title bar settles after the
        // window opens, so the icon is put back once that has run.
        DispatchQueue.main.async { [weak window] in
            if let window { _ = setDocumentIcon(in: window) }
        }
    }

    /// True when the button's icon was not ours and now is.
    private static func setDocumentIcon(in window: NSWindow) -> Bool {
        guard let icon = documentIcon,
            let button = window.standardWindowButton(.documentIconButton),
            button.image !== icon
        else { return false }
        button.image = icon
        return true
    }

    var body: some View {
        Group {
            switch session.state {
            case .locked(let url):
                LockedView(session: session, url: url)
                    .id(session.lockEpoch)  // a fresh, empty password field after every lock
            case .unlocked(_, let vault):
                RecordBrowserView(session: session, vault: vault)
            }
        }
        // On the Group, not on the outer view that holds the other alert, so the two
        // alerts do not compete.
        .alert("Export without encryption?", isPresented: $session.isShowingExportWarning) {
            Button("Export") { session.exportRecords() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The export file will hold every password in plain text. Anyone who can open it can read them. Keep it somewhere safe and delete it when you are done.")
        }
        .frame(minWidth: 720, minHeight: 420)
        // The file's display name, as Finder shows it, so the Window menu and the title bar
        // tell the databases apart. `navigationTitle` keeps SwiftUI from putting the scene's
        // title back; the window accessor sets the title and the proxy icon with its path
        // menu (`representedURL`) itself, because `navigationDocument` can show the file's
        // folder in place of the name. There is no subtitle: the record count sits under the
        // search field (`RecordBrowserView`).
        .navigationTitle(Self.title(for: session.databaseURL))
        .background(
            WindowReader { [url = session.databaseURL] window in
                guard let window else { return }
                let title = Self.title(for: url)
                if window.title != title { window.title = title }
                if window.representedURL != url { window.representedURL = url }
                Self.showDocumentIcon(in: window)
            })
        // Tells the menu commands which database they act on while this is the front window.
        .focusedSceneValue(\.databaseSession, session)
        .overlay {
            if session.isCreating {
                ProgressView("Creating database…")
                    .padding(24)
                    .background(.regularMaterial, in: .rect(cornerRadius: 12))
            }
        }
        .sheet(isPresented: $session.isShowingNewDatabaseSheet) {
            NewDatabaseSheet { password in
                session.createDatabase(password: password)
            }
        }
        .sheet(isPresented: $session.isShowingChangePasswordSheet) {
            ChangePasswordSheet(session: session)
        }
        .alert(item: $session.alert) { alert in
            Alert(title: Text(alert.title), message: Text(alert.message))
        }
    }
}

/// The notices for the open database, one compact line each: a database that cannot be saved
/// to (`DatabaseSession.readOnlyReason`), a problem with the file on disk
/// (`DatabaseSession.fileProblem`), and iCloud copies that could not be merged
/// (`DatabaseSession.conflictProblem`). Shown at the top of the detail pane, never over the
/// list column, whose search field the sidebar floats above the window's own insets.
struct FileNoticeBanners: View {
    let session: DatabaseSession

    var body: some View {
        VStack(spacing: 0) {
            if session.isOfferingTouchID {
                TouchIDOfferBanner(
                    fileName: session.databaseURL.lastPathComponent,
                    accept: { session.acceptTouchIDOffer() },
                    decline: { session.declineTouchIDOffer() })
            }
            if let notice = session.copyNotice {
                CopyNoticeBanner(text: notice) { session.dismissCopyNotice() }
            }
            if let reason = session.readOnlyReason {
                FileNoticeBanner(
                    summary: "Read-only — this account cannot change the file",
                    detail: "Read-only: \(reason). To edit, ask the owner of the file to give your account write access (Get Info → Sharing & Permissions).",
                    systemImage: "lock.fill")
            }
            if let problem = session.fileProblem {
                FileNoticeBanner(summary: problem.summary, detail: problem.message)
            }
            if let problem = session.conflictProblem {
                FileNoticeBanner(
                    summary: "A conflicting copy of this database could not be merged",
                    detail: problem)
            }
        }
    }
}

/// The offer to unlock this database with Touch ID, made after a master-password unlock
/// (`DatabaseSession.isOfferingTouchID`). Non-modal; stays until answered or the database locks.
private struct TouchIDOfferBanner: View {
    let fileName: String
    let accept: () -> Void
    let decline: () -> Void

    private var question: String { "Use Touch ID to unlock “\(fileName)”?" }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "touchid")
                    .foregroundStyle(.duplicateText)
                    .accessibilityHidden(true)
                Text(question)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(question)
                Spacer(minLength: 8)
                Button("Not Now", action: decline)
                    .help("Keep asking for the master password")
                Button("Use Touch ID", action: accept)
                    .buttonStyle(.borderedProminent)
                    .help("Unlock this database with Touch ID from now on")
            }
            .controlSize(.small)
            .font(.callout)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 5)
            .background(.pink.opacity(0.12))
            .accessibilityElement(children: .contain)
            .task { announce(question) }
            Divider()
        }
    }
}

/// What copying records in did, in one line ("2 duplicate records were created."), with a
/// button to dismiss it. Unlike the file notices it is news, not a state, so it also goes
/// by itself (`DatabaseSession.copyNotice`).
private struct CopyNoticeBanner: View {
    let text: String
    let dismiss: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "info.circle.fill")
                    .foregroundStyle(.duplicateText)
                    .accessibilityHidden(true)
                Text(text)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 8)
                Button(action: dismiss) {
                    Image(systemName: "xmark")
                        .foregroundStyle(.secondaryText)
                }
                .buttonStyle(.plain)
                .help("Dismiss")
                .accessibilityLabel("Dismiss")
            }
            .font(.callout)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 5)
            .background(.pink.opacity(0.12))
            .accessibilityElement(children: .contain)
            // Said once when it appears and again when the next one replaces it.
            .task(id: text) { announce(text) }
            Divider()
        }
    }
}

/// A non-modal notice in one line: an icon and a short summary, truncated if the pane is
/// narrow. Clicking it (it ends in "Info") shows the full explanation in a popover. It goes
/// when the problem does.
private struct FileNoticeBanner: View {
    let summary: String
    let detail: String
    var systemImage = "exclamationmark.triangle.fill"

    @State private var isShowingDetail = false

    var body: some View {
        VStack(spacing: 0) {
            Button { isShowingDetail.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: systemImage)
                    Text(summary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 8)
                    Label("Info", systemImage: "info.circle")
                        .foregroundStyle(.secondaryText)
                        .fixedSize()
                }
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 5)
                .background(.yellow.opacity(0.2))
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Show the full explanation")
            .accessibilityLabel(summary)
            .accessibilityHint("Shows the full explanation")
            .task(id: summary) { announce(summary) }
            .popover(isPresented: $isShowingDetail, arrowEdge: .bottom) {
                Text(detail)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: 320, alignment: .leading)
                    .padding(14)
                    .textSelection(.enabled)
            }
            Divider()
        }
    }
}

/// Holds the window a view is in, without making the view depend on it.
private final class WindowHolder {
    weak var window: NSWindow?
}

/// The unlock screen. The check itself is `DatabaseSession.unlock`; this view holds the typed
/// password and shows the result.
private struct LockedView: View {
    let session: DatabaseSession
    let url: URL

    @Environment(\.dismissWindow) private var dismissWindow

    @State private var password = ""
    @FocusState private var isFocused: Bool
    /// The window this view is in, for telling whether it is key. Not observed.
    @State private var host = WindowHolder()

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "lock.fill")
                .font(.system(size: 28))
                .foregroundStyle(.secondary)
                .frame(width: 64, height: 64)
                .background(.quaternary, in: .circle)
                .accessibilityHidden(true)
            Text(url.lastPathComponent)
                .font(.title3.weight(.semibold))
                .lineLimit(2)
                .truncationMode(.middle)
                .accessibilityLabel("\(url.lastPathComponent), locked")
                .accessibilityAddTraits(.isHeader)
            if let notice = session.lockNotice {
                Text(notice)
                    .foregroundStyle(.secondaryText)
            }
            SecureField("Master password", text: $password)
                .textFieldStyle(.roundedBorder)
                .controlSize(.large)
                .focused($isFocused)
                .disabled(session.isUnlocking)
                .onSubmit(submit)
                .onChange(of: password) { session.clearUnlockProblem() }
            if let problem = session.unlockProblem {
                Text(problem.message)
                    .font(.callout)
                    .foregroundStyle(.errorText)
                    .fixedSize(horizontal: false, vertical: true)
                    .task(id: problem.message) { announce(problem.message) }
                if problem.offersOpenDatabase {
                    Button("Open Database…") { openMovedDatabase() }
                }
            }
            Button(action: submit) {
                Text("Unlock").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .disabled(session.isUnlocking)
            if session.offersTouchIDUnlock {
                Button {
                    session.unlockWithTouchID()
                } label: {
                    Label("Unlock with Touch ID", systemImage: "touchid")
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.large)
                .disabled(session.isUnlocking)
                .help("Unlock with Touch ID")
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 340)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // The password field starts with focus. Setting it in onAppear alone is often lost
        // on macOS because the window is not key yet, so ask again once the view is up and
        // whenever the app comes back to the front (say, after waking from sleep).
        .defaultFocus($isFocused, true)
        .background(WindowReader { [host] in host.window = $0 })
        .task {
            try? await Task.sleep(for: .milliseconds(100))
            isFocused = true
            session.refreshTouchIDUnlockAvailability()
            // On appear, only a window that has not been locked yet prompts by itself. After
            // a lock the view appears at once (⌘L, or the Mac going to sleep), and prompting
            // then would undo the lock; the next time the window comes to the front it does.
            if session.lockEpoch == 0 { promptTouchIDIfFront() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            isFocused = true
            promptTouchIDIfFront()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            guard let window = note.object as? NSWindow, window === host.window else { return }
            promptTouchIDIfFront()
        }
        .onChange(of: session.isUnlocking) { _, isUnlocking in
            if !isUnlocking { isFocused = true }
        }
    }

    private func submit() {
        session.unlock(password: password)
    }

    /// Prompts for Touch ID by itself (at most once per lock, which the session keeps) when
    /// this window is the key window of the active app and nothing has been typed.
    private func promptTouchIDIfFront() {
        guard NSApp.isActive, host.window?.isKeyWindow == true, password.isEmpty else { return }
        session.promptTouchIDAutomatically()
    }

    /// For a file that has gone away: the one the user chooses opens in its own window, and
    /// this window, which has nothing to unlock, closes.
    private func openMovedDatabase() {
        if session.openAnotherDatabase() { dismissWindow(value: session.id) }
    }
}

/// Asks for the new master password twice. The check is the core's `NewMasterPassword`;
/// this view only shows its result.
struct NewDatabaseSheet: View {
    let onContinue: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var confirmation = ""
    @State private var problem: NewMasterPassword.Problem?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("New Database")
                .font(.headline)
            SecureField("Master password", text: $password)
            SecureField("Confirm master password", text: $confirmation)
                .onSubmit(submit)
            if let problem {
                Text(message(for: problem))
                    .foregroundStyle(.errorText)
                    .fixedSize(horizontal: false, vertical: true)
                    .task(id: problem) { announce(message(for: problem)) }
            }
            Text("If you forget this master password, your data is gone. There is no way to recover it.")
                .font(.callout)
                .foregroundStyle(.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Continue", action: submit)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(20)
        .frame(width: 380)
    }

    private func submit() {
        problem = NewMasterPassword.validate(password, confirmation: confirmation)
        guard problem == nil else { return }
        let chosen = password
        password = ""
        confirmation = ""
        dismiss()
        onContinue(chosen)
    }

    private func message(for problem: NewMasterPassword.Problem) -> String {
        switch problem {
        case .empty: "Enter a master password."
        case .mismatch: "The two passwords do not match."
        }
    }
}

/// Asks for the current master password and the new one twice. The new pair is checked by
/// the core's `NewMasterPassword`; the work and the current password's check are
/// `DatabaseSession.changePassword`. The fields are cleared whenever the sheet goes away.
private struct ChangePasswordSheet: View {
    let session: DatabaseSession

    @Environment(\.dismiss) private var dismiss
    @State private var current = ""
    @State private var new = ""
    @State private var confirmation = ""
    @State private var problem: NewMasterPassword.Problem?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Change Master Password")
                .font(.headline)
            SecureField("Current master password", text: $current)
            SecureField("New master password", text: $new)
            SecureField("Confirm new master password", text: $confirmation)
                .onSubmit(submit)
            if let problem {
                Text(message(for: problem))
                    .foregroundStyle(.errorText)
                    .fixedSize(horizontal: false, vertical: true)
                    .task(id: problem) { announce(message(for: problem)) }
            } else if let message = session.passwordChangeProblem {
                Text(message)
                    .foregroundStyle(.errorText)
                    .fixedSize(horizontal: false, vertical: true)
                    .task(id: message) { announce(message) }
            }
            Text("If you forget this master password, your data is gone. There is no way to recover it.")
                .font(.callout)
                .foregroundStyle(.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                if session.isChangingPassword {
                    ProgressView()
                        .controlSize(.small)
                    Text("Changing master password…")
                        .foregroundStyle(.secondaryText)
                }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(session.isChangingPassword)
                Button("Change Password", action: submit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(session.isChangingPassword)
            }
        }
        .textFieldStyle(.roundedBorder)
        .disabled(session.isChangingPassword)
        .padding(20)
        .frame(width: 400)
        .interactiveDismissDisabled(session.isChangingPassword)
        .onChange(of: current) { clearProblems() }
        .onChange(of: new) { clearProblems() }
        .onChange(of: confirmation) { clearProblems() }
        .onDisappear {
            current = ""
            new = ""
            confirmation = ""
        }
    }

    private func clearProblems() {
        problem = nil
        session.clearPasswordChangeProblem()
    }

    private func submit() {
        guard !session.isChangingPassword else { return }
        problem = NewMasterPassword.validate(new, confirmation: confirmation)
        guard problem == nil else { return }
        session.changePassword(current: current, new: new)
    }

    private func message(for problem: NewMasterPassword.Problem) -> String {
        switch problem {
        case .empty: "Enter a new master password."
        case .mismatch: "The two new passwords do not match."
        }
    }
}
#else
struct ContentView: View {
    var body: some View {
        Text("Coming later")
            .font(.title)
            .padding()
    }
}
#endif
