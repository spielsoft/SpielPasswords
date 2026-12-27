import SpielPasswordsCore
import SwiftUI
import UniformTypeIdentifiers

/// The name a database goes by in titles and lists: what Finder shows on the Mac, with or
/// without the extension as Finder is set; the file name without its extension on iOS.
extension URL {
    nonisolated var databaseTitle: String {
        #if os(macOS)
        FileManager.default.displayName(atPath: path)
        #else
        deletingPathExtension().lastPathComponent
        #endif
    }

    /// The name the unlock screen and the device-unlock offer show: the file name on the
    /// Mac, where the title bar shows it too; the title, without the extension, on iOS.
    nonisolated var unlockName: String {
        #if os(macOS)
        lastPathComponent
        #else
        databaseTitle
        #endif
    }
}

/// A database window's only view: one screen for each state of its `DatabaseSession`. The
/// title bar's file name and proxy icon, the minimum window size, and the actions of the
/// Mac's flows (Export, Open Database, New Database) are the Mac's; the rest is shared
/// with iOS, where this is the window of one database on an iPad. The iOS main window shows
/// the same screens as columns of its own split view (`DatabaseSplitView`).
struct ContentView: View {
    @Bindable var session: DatabaseSession

    #if os(macOS)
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
    #endif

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
        .exportWarning(for: session)
        #if os(macOS)
        .frame(minWidth: 720, minHeight: 420)
        // The file's display name, as Finder shows it, so the Window menu and the title bar
        // tell the databases apart. `navigationTitle` keeps SwiftUI from putting the scene's
        // title back; the window accessor sets the title and the proxy icon with its path
        // menu (`representedURL`) itself, because `navigationDocument` can show the file's
        // folder in place of the name. There is no subtitle: the record count sits under the
        // search field (`RecordBrowserView`).
        .navigationTitle(session.databaseURL.databaseTitle)
        .background(
            WindowReader { [url = session.databaseURL] window in
                guard let window else { return }
                let title = url.databaseTitle
                if window.title != title { window.title = title }
                if window.representedURL != url { window.representedURL = url }
                Self.showDocumentIcon(in: window)
            })
        #endif
        .databaseSessionPanels(for: session)
        #if os(iOS)
        // Standalone iPad windows keep shortcuts scoped to their own session.
        .iosDatabaseKeyboardShortcuts(session: session)
        #endif
    }
}

extension View {
    /// The warning before an unencrypted export. On the Group of the screens, not on the outer
    /// view that holds the other alert (`databaseSessionPanels`), so the two alerts do not
    /// compete.
    func exportWarning(for session: DatabaseSession) -> some View {
        modifier(ExportWarning(session: session))
    }

    /// What a database's window, or the iOS main window while it is selected, presents besides
    /// the export warning and the delete confirmation: the scene value, the creating overlay,
    /// the sheets, the session's alert, and (on iOS) the Save As… exporter.
    ///
    /// `presentedFromRoot` is true where the session's alert and its Save As… exporter are
    /// presented from higher up (the iOS main window, which shows them from its root so that
    /// they appear whichever column is in front).
    func databaseSessionPanels(
        for session: DatabaseSession, presentedFromRoot: Bool = false
    ) -> some View {
        modifier(DatabaseSessionPanels(session: session, presentedFromRoot: presentedFromRoot))
    }
}

private struct ExportWarning: ViewModifier {
    @Bindable var session: DatabaseSession

    func body(content: Content) -> some View {
        content
            .alert("Export without encryption?", isPresented: $session.isShowingExportWarning) {
                // The Mac asks where to save with its Save panel; iOS with the system's file
                // exporter (`sessionFileExporter`). Both are `DatabaseSession.exportRecords`.
                Button("Export") { session.exportRecords() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The export file will hold every password in plain text. Anyone who can open it can read them. Keep it somewhere safe and delete it when you are done.")
            }
    }
}

#if os(iOS)
extension View {
    /// The system's file exporter for the export that `DatabaseSession.exportRecords` has
    /// made. It is attached to the records column, which is on screen when Export is chosen,
    /// and sits on a view of its own: beside the window's alerts and sheets it was never
    /// presented. (Save As…'s exporter is part of the window's panels, because its alert can
    /// come while another column is showing.)
    func sessionFileExporter(for session: DatabaseSession) -> some View {
        background {
            Color.clear.modifier(SessionFileExporter(session: session))
        }
    }
}

/// The exporter for Save As… (`DatabaseSession.beginSaveAs()`).
private struct SessionSaveAsExporter: ViewModifier {
    @Bindable var session: DatabaseSession

    func body(content: Content) -> some View {
        content
            .fileExporter(
                isPresented: $session.isShowingSaveAsExporter, item: session.saveAsFile,
                contentTypes: [DatabaseFileType.utType],
                defaultFilename: DatabaseSession.saveAsName(for: session.databaseURL)
                    + "." + DatabaseFileType.filenameExtension
            ) { result in
                session.finishSaveAs(result)
            } onCancellation: {
                session.cancelSaveAs()
            }
            // Dismissed some other way than by its own buttons.
            .onChange(of: session.isShowingSaveAsExporter) { _, isShowing in
                if !isShowing { session.cancelSaveAs() }
            }
    }
}

private struct SessionFileExporter: ViewModifier {
    @Bindable var session: DatabaseSession

    func body(content: Content) -> some View {
        content
            .fileExporter(
                isPresented: $session.isShowingFileExporter, item: session.exportFile,
                contentTypes: [.json], defaultFilename: DatabaseSession.exportFileName
            ) { result in
                session.finishExport(result)
            } onCancellation: {
                session.cancelExport()
            }
            // Dismissed some other way than by its own buttons.
            .onChange(of: session.isShowingFileExporter) { _, isShowing in
                if !isShowing { session.cancelExport() }
            }
    }
}
#endif

private struct DatabaseSessionPanels: ViewModifier {
    @Bindable var session: DatabaseSession
    let presentedFromRoot: Bool

    func body(content: Content) -> some View {
        content
            // Tells the menu commands which database they act on while this is the front window.
            .focusedSceneValue(\.databaseSession, session)
            .overlay {
                if session.isCreating {
                    ProgressView("Creating database…")
                        .padding(24)
                        .background(.regularMaterial, in: .rect(cornerRadius: 12))
                }
            }
            // The Mac makes the file where the Save panel says (`DatabaseSession.createDatabase`);
            // iOS has its own order, with the system's file exporter.
            #if os(macOS)
            .sheet(isPresented: $session.isShowingNewDatabaseSheet) {
                NewDatabaseSheet { password in
                    session.createDatabase(password: password)
                }
            }
            #endif
            .sheet(isPresented: $session.isShowingChangePasswordSheet) {
                ChangePasswordSheet(session: session)
            }
            #if os(macOS)
            .alert(item: $session.alert) {
                SessionAlert.make($0) { session.beginSaveAs() }
            }
            #else
            // Each on a view of its own, so that neither competes with the sheets and alerts
            // above for the one presentation a view can make.
            .background {
                if !presentedFromRoot {
                    Color.clear.alert(item: $session.alert) {
                        SessionAlert.make($0) { session.beginSaveAs() }
                    }
                }
            }
            .background {
                if !presentedFromRoot { Color.clear.modifier(SessionSaveAsExporter(session: session)) }
            }
            #endif
    }
}

/// The alert for the session's messages: a failed write offers Save As… beside Not Now.
enum SessionAlert {
    static func make(_ alert: AppAlert, saveAs: @escaping () -> Void) -> Alert {
        if alert.offersSaveAs {
            return Alert(
                title: Text(alert.title), message: Text(alert.message),
                primaryButton: .default(Text("Save As…"), action: saveAs),
                secondaryButton: .cancel(Text("Not Now")))
        }
        return Alert(title: Text(alert.title), message: Text(alert.message))
    }
}

/// The words of the notice that changes could not be written (`DatabaseSession.hasUnwrittenChanges`),
/// shared by the Mac's banner and iOS's row.
private enum UnwrittenChangesNotice {
    static func text(name: String) -> String { "Changes to “\(name)” are not saved." }
}

/// The words of the read-only notice. The Mac's are about accounts and Get Info; iOS has
/// neither, and a file provider's refusal is fixed where the file is stored.
private enum ReadOnlyNotice {
    #if os(macOS)
    static let summary = "Read-only — this account cannot change the file"

    static func detail(reason: String) -> String {
        "Read-only: \(reason). To edit, ask the owner of the file to give your account write access (Get Info → Sharing & Permissions)."
    }
    #else
    static let summary = "Read-only — the file cannot be changed"

    static func detail(reason: String) -> String {
        "Read-only: \(reason). To edit, make the file writable where it is stored (in the Files app, or in the app that provides the location)."
    }
    #endif
}

#if os(macOS)
/// The notices for the open database, one compact line each: a database that cannot be saved
/// to (`DatabaseSession.readOnlyReason`), a problem with the file on disk
/// (`DatabaseSession.fileProblem`), and iCloud copies that could not be merged
/// (`DatabaseSession.conflictProblem`). They sit at the top of the detail pane, never over
/// the list column, whose search field the sidebar floats above the window's own insets.
/// iOS shows the same notices as rows of the records list (`FileNoticeRows`).
struct FileNoticeBanners: View {
    let session: DatabaseSession

    var body: some View {
        VStack(spacing: 0) {
            if session.isOfferingTouchID {
                TouchIDOfferBanner(
                    fileName: session.databaseURL.unlockName,
                    accept: { session.acceptTouchIDOffer() },
                    decline: { session.declineTouchIDOffer() })
            }
            if session.hasUnwrittenChanges {
                UnwrittenChangesBanner(
                    text: UnwrittenChangesNotice.text(name: session.databaseURL.unlockName),
                    saveAs: { session.beginSaveAs() })
            }
            if let notice = session.lostChangesNotice {
                CopyNoticeBanner(text: notice) { session.dismissLostChangesNotice() }
            }
            if let notice = session.copyNotice {
                CopyNoticeBanner(text: notice) { session.dismissCopyNotice() }
            }
            if let reason = session.readOnlyReason {
                FileNoticeBanner(
                    summary: ReadOnlyNotice.summary,
                    detail: ReadOnlyNotice.detail(reason: reason),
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

    private var question: String { DeviceUnlock.offerQuestion(fileName: fileName) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: DeviceUnlock.symbol)
                    .foregroundStyle(.duplicateText)
                    .accessibilityHidden(true)
                Text(question)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(question)
                Spacer(minLength: 8)
                Button("Not Now", action: decline)
                    .help("Keep asking for the master password")
                Button(DeviceUnlock.offerAcceptTitle, action: accept)
                    .buttonStyle(.borderedProminent)
                    .help(DeviceUnlock.offerHelp)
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

/// Changes that could not be written (`DatabaseSession.hasUnwrittenChanges`), with the Save As…
/// button. It stays until a write succeeds or the database is saved as a new file.
private struct UnwrittenChangesBanner: View {
    let text: String
    let saveAs: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.duplicateText)
                    .accessibilityHidden(true)
                Text(text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(text)
                Spacer(minLength: 8)
                Button("Save As…", action: saveAs)
                    .buttonStyle(.borderedProminent)
                    .help("Save the database to a new file")
            }
            .controlSize(.small)
            .font(.callout)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 5)
            .background(.pink.opacity(0.12))
            .accessibilityElement(children: .contain)
            .task(id: text) { announce(text) }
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
#endif

#if os(iOS)
/// The notices of `FileNoticeBanners` as the first section of the records list, scrolling
/// with the rows as the notices of Notes and Settings do: the device-unlock offer
/// (`DatabaseSession.isOfferingTouchID`), the copy notice, and the file notices. Each is a row
/// with its symbol and text, which wraps, and its buttons on a line of their own. The rows
/// keep the list's own background.
struct FileNoticeRows: View {
    let session: DatabaseSession

    var body: some View {
        if hasNotices {
            Section {
                if session.isOfferingTouchID {
                    TouchIDOfferRow(
                        fileName: session.databaseURL.unlockName,
                        accept: { session.acceptTouchIDOffer() },
                        decline: { session.declineTouchIDOffer() })
                }
                if session.hasUnwrittenChanges {
                    UnwrittenChangesRow(
                        text: UnwrittenChangesNotice.text(name: session.databaseURL.unlockName),
                        saveAs: { session.beginSaveAs() })
                }
                if let notice = session.lostChangesNotice {
                    CopyNoticeRow(text: notice) { session.dismissLostChangesNotice() }
                }
                if let notice = session.copyNotice {
                    CopyNoticeRow(text: notice) { session.dismissCopyNotice() }
                }
                if let reason = session.readOnlyReason {
                    FileNoticeRow(
                        summary: ReadOnlyNotice.summary,
                        detail: ReadOnlyNotice.detail(reason: reason), systemImage: "lock.fill")
                }
                if let problem = session.fileProblem {
                    FileNoticeRow(summary: problem.summary, detail: problem.message)
                }
                if let problem = session.conflictProblem {
                    FileNoticeRow(
                        summary: "A conflicting copy of this database could not be merged",
                        detail: problem)
                }
            }
        }
    }

    private var hasNotices: Bool { Self.hasNotices(session) }

    /// Whether any notice row shows, so the empty list's message can sit below them.
    static func hasNotices(_ session: DatabaseSession) -> Bool {
        session.isOfferingTouchID || session.hasUnwrittenChanges || session.lostChangesNotice != nil
            || session.copyNotice != nil || session.readOnlyReason != nil
            || session.fileProblem != nil || session.conflictProblem != nil
    }
}

/// A notice row: the symbol and the text beside it, and the buttons below, side by side.
private struct NoticeRow<Buttons: View>: View {
    let systemImage: String
    var tint: Color = .primary
    let text: String
    @ViewBuilder let buttons: Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: systemImage)
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
                Text(text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 12) {
                buttons
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }
}

/// The offer to unlock this database with the device's Face ID, Touch ID, or passcode, made
/// after a master-password unlock (`DatabaseSession.isOfferingTouchID`). Stays until answered
/// or the database locks.
private struct TouchIDOfferRow: View {
    let fileName: String
    let accept: () -> Void
    let decline: () -> Void

    private var question: String { DeviceUnlock.offerQuestion(fileName: fileName) }

    var body: some View {
        NoticeRow(systemImage: DeviceUnlock.symbol, tint: .duplicateText, text: question) {
            Button("Not Now", action: decline)
                .accessibilityHint("Keep asking for the master password")
            Button(DeviceUnlock.offerAcceptTitle, action: accept)
                .buttonStyle(.borderedProminent)
                .accessibilityHint(DeviceUnlock.offerHelp)
        }
        .task { announce(question) }
    }
}

/// Changes that could not be written (`DatabaseSession.hasUnwrittenChanges`), with the Save As…
/// button. It stays until a write succeeds or the database is saved as a new file.
private struct UnwrittenChangesRow: View {
    let text: String
    let saveAs: () -> Void

    var body: some View {
        NoticeRow(systemImage: "exclamationmark.triangle.fill", tint: .duplicateText, text: text) {
            Button("Save As…", action: saveAs)
                .buttonStyle(.borderedProminent)
                .accessibilityHint("Saves the database to a new file")
        }
        .task(id: text) { announce(text) }
    }
}

/// What copying records in did (`DatabaseSession.copyNotice`), with a button to dismiss it.
private struct CopyNoticeRow: View {
    let text: String
    let dismiss: () -> Void

    var body: some View {
        NoticeRow(systemImage: "info.circle.fill", tint: .duplicateText, text: text) {
            Button("Dismiss", action: dismiss)
        }
        // Said once when it appears and again when the next one replaces it.
        .task(id: text) { announce(text) }
    }
}

/// A notice about the file: the summary, and an Info button that shows the full explanation
/// in a popover. It goes when the problem does.
private struct FileNoticeRow: View {
    let summary: String
    let detail: String
    var systemImage = "exclamationmark.triangle.fill"

    @State private var isShowingDetail = false

    var body: some View {
        NoticeRow(systemImage: systemImage, text: summary) {
            Button("Info", systemImage: "info.circle") { isShowingDetail.toggle() }
                .accessibilityHint("Shows the full explanation")
                .popover(isPresented: $isShowingDetail) {
                    Text(detail)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(width: 320, alignment: .leading)
                        .padding(14)
                        .textSelection(.enabled)
                        .presentationCompactAdaptation(.popover)
                }
        }
        .task(id: summary) { announce(summary) }
    }
}
#endif

#if os(macOS)
/// Holds the window a view is in, without making the view depend on it.
private final class WindowHolder {
    weak var window: NSWindow?
}
#endif

/// The unlock screen. The check itself is `DatabaseSession.unlock`; this view holds the typed
/// password and shows the result.
struct LockedView: View {
    let session: DatabaseSession
    let url: URL
    /// False where the navigation title already names the database.
    var showsName = true

    @State private var password = ""
    @FocusState private var isFocused: Bool
    #if os(macOS)
    @Environment(\.dismissWindow) private var dismissWindow

    /// The window this view is in, for telling whether it is key. Not observed.
    @State private var host = WindowHolder()
    #else
    @Environment(\.scenePhase) private var scenePhase
    @Environment(PrivacyCoverExemption.self) private var coverExemption: PrivacyCoverExemption?
    /// Tells this screen from the one that replaces it after a lock.
    @State private var screenID = UUID()
    #endif

    var body: some View {
        Group {
            #if os(iOS)
            if session.isRequestingDeviceUnlock {
                // Behind the system's prompt there is nothing to type in or press, only the
                // database's name.
                if showsName {
                    VStack(spacing: 14) {
                        lockSymbol.accessibilityHidden(true)
                        nameLabel
                    }
                    .padding(24)
                } else {
                    Color.clear
                }
            } else {
                // Keep every control reachable above the keyboard and in short windows.
                ScrollView {
                    unlockForm
                        .frame(maxWidth: .infinity)
                }
                // Under the title where there is one, so the form stays put when the keyboard
                // comes and goes and is all above it on a small iPhone.
                .defaultScrollAnchor(showsName ? .center : .top, for: .alignment)
                .scrollDismissesKeyboard(.interactively)
                // A tap outside the field puts the keyboard away.
                .contentShape(.rect)
                .onTapGesture { isFocused = false }
            }
            #else
            unlockForm
            #endif
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // The password field starts with focus. Setting it in onAppear alone is often lost
        // on macOS because the window is not key yet, so ask again once the view is up and
        // whenever the app comes back to the front (say, after waking from sleep).
        // On iOS the keyboard waits for a tap on the field, so that it does not cover the
        // other way to unlock.
        #if os(macOS)
        .defaultFocus($isFocused, true)
        .background(WindowReader { [host] in host.window = $0 })
        #endif
        #if os(iOS)
        // Before the first frame, so a prompt that comes by itself is not preceded by the
        // password field.
        .onAppear {
            coverExemption?.begin(session, screen: screenID)
            session.clearUnlockProblem()
            arrive()
        }
        .onDisappear { coverExemption?.end(screen: screenID) }
        #else
        .task {
            // Starts the download of a file iCloud has not downloaded, and reads the header
            // of one whose identity is not known yet; the screen shows the wait.
            session.prepareFile(refusingOtherFiles: false)
            // A cancelled task means the view has gone away: it must not take focus or
            // prompt for Touch ID.
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            isFocused = true
            session.refreshTouchIDUnlockAvailability()
            // On appear, only a window that has not been locked yet prompts by itself. After
            // a lock the view appears at once (⌘L, or the Mac going to sleep), and prompting
            // then would undo the lock; the next time the window comes to the front it does.
            if session.lockEpoch == 0 { promptTouchIDIfFront() }
        }
        #endif
        #if os(iOS)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { arrive() }
        }
        // A lock may have come during a prompt or a password check, which used up the arrival.
        .onChange(of: session.isUnlocking) { _, isUnlocking in
            if !isUnlocking { arrive() }
        }
        // The identity arrives (or the download ends) after the screen did; the device
        // unlock it makes possible is offered then.
        .onChange(of: session.databaseID) { arrive() }
        .onChange(of: session.isDownloading) { _, isDownloading in
            if !isDownloading { arrive() }
        }
        #else
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            isFocused = true
            session.prepareFile(refusingOtherFiles: false)
            promptTouchIDIfFront()
        }
        .onChange(of: session.databaseID) { promptTouchIDIfFront() }
        .onChange(of: session.isDownloading) { _, isDownloading in
            if !isDownloading { promptTouchIDIfFront() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            guard let window = note.object as? NSWindow, window === host.window else { return }
            promptTouchIDIfFront()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            session.cancelTouchIDUnlock()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { note in
            guard let window = note.object as? NSWindow, window === host.window else { return }
            session.cancelTouchIDUnlock()
        }
        .onDisappear { session.cancelTouchIDUnlock() }
        .onChange(of: session.isUnlocking) { _, isUnlocking in
            if !isUnlocking { isFocused = true }
        }
        #endif
    }

    private var unlockForm: some View {
        VStack(spacing: 14) {
            #if os(macOS)
            if let request = session.embeddedTouchIDRequest {
                MacEmbeddedTouchIDView(request: request)
                    .id(request.id)
                    .frame(width: 64, height: 64)
                    .accessibilityLabel("Touch ID authentication")
            } else {
                lockSymbol
            }
            #else
            lockSymbol
                .accessibilityLabel("Locked")
                .accessibilityHidden(showsName)  // the name says it
            #endif
            if showsName { nameLabel }
            if let notice = session.lockNotice {
                Text(notice)
                    .foregroundStyle(.secondaryText)
            }
            if session.isDownloading {
                // The file is in iCloud and has not been downloaded (or was given back to
                // iCloud to save space); unlocking waits for it.
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Downloading from iCloud…")
                }
                .foregroundStyle(.secondaryText)
                .accessibilityElement(children: .combine)
                .task { announce("Downloading from iCloud") }
            }
            #if os(macOS)
            if session.embeddedTouchIDRequest == nil {
                masterPasswordControls
            }
            #else
            masterPasswordControls
            #endif
            #if os(macOS)
            if session.embeddedTouchIDRequest != nil {
                Text("Touch ID to unlock this database")
                    .font(.callout)
                    .foregroundStyle(.secondaryText)
                Button("Use Master Password") { session.cancelTouchIDUnlock() }
                    .keyboardShortcut(.cancelAction)
            } else if session.offersTouchIDUnlock {
                touchIDUnlockButton
            }
            #else
            if session.offersTouchIDUnlock {
                touchIDUnlockButton
            }
            #endif
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 340)
        .padding(.horizontal, 24)
        #if os(iOS)
        .padding(.vertical, 8)
        #else
        .padding(.vertical, 24)
        #endif
    }

    private var nameLabel: some View {
        Text(url.unlockName)
            .font(.title3.weight(.semibold))
            .lineLimit(2)
            .truncationMode(.middle)
            .accessibilityLabel("\(url.unlockName), locked")
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private var masterPasswordControls: some View {
        SecureField("Master password", text: $password)
            #if os(iOS)
            .submitLabel(.go)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            #endif
            .textFieldStyle(.roundedBorder)
            .controlSize(.large)
            .focused($isFocused)
            #if os(macOS)
            .onAppear { isFocused = true }
            // Not on iOS, where disabling the field drops the keyboard during every check.
            .disabled(session.isUnlocking)
            #endif
            .onSubmit {
                #if os(iOS)
                isFocused = true  // Go keeps the keyboard, ready for another try.
                #endif
                submit()
            }
            .onChange(of: password) { session.clearUnlockProblem() }
        if let problem = session.unlockProblem {
            Text(problem.message)
                .font(.callout)
                .foregroundStyle(.errorText)
                .fixedSize(horizontal: false, vertical: true)
                .task(id: problem.message) { announce(problem.message) }
            // The Open panel is the Mac's; iOS offers the file picker from the database list.
            #if os(macOS)
            if problem.offersOpenDatabase {
                Button("Open Database…") { openMovedDatabase() }
            }
            #endif
        }
        Button(action: submit) {
            Text("Unlock").frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .keyboardShortcut(.defaultAction)
        .disabled(session.isUnlocking || session.isDownloading)
    }

    private var lockSymbol: some View {
        Image(systemName: "lock.fill")
            .font(.system(size: 28))
            .foregroundStyle(.secondary)
            .frame(width: 64, height: 64)
            .background(.quaternary, in: .circle)
            #if os(macOS)
            .accessibilityHidden(true)
            #endif
    }

    private var touchIDUnlockButton: some View {
        Button {
            session.unlockWithTouchID()
        } label: {
            Label(DeviceUnlock.unlockTitle, systemImage: DeviceUnlock.symbol)
                .frame(maxWidth: .infinity)
        }
        .controlSize(.large)
        .disabled(session.isUnlocking || session.isDownloading)
        .help(DeviceUnlock.unlockTitle)
    }

    /// Nothing is submitted while an unlock is running (Touch ID, or one handed on from
    /// another window). The typed password stays in the field for the next try.
    private func submit() {
        guard !session.isUnlocking else { return }
        session.unlock(password: password)
    }

    #if os(iOS)
    /// The unlock screen is showing in an active scene (it appeared in one, or the scene
    /// became active): refreshes whether device unlock is on, and with nothing typed prompts
    /// for it by itself, at most once per lock (which the session keeps). Otherwise the
    /// password form shows, and its field takes the keyboard only when it is tapped. Every
    /// iOS lock happens while the scene is not active, so a screen that appears locked never
    /// prompts at once and cannot undo the lock.
    private func arrive() {
        guard scenePhase == .active, !session.isUnlocking else { return }
        session.prepareFile(refusingOtherFiles: false)
        session.refreshTouchIDUnlockAvailability()
        if password.isEmpty { session.promptTouchIDAutomatically() }
    }
    #else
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
    #endif
}

/// Asks for the new master password twice. The check is the core's `NewMasterPassword`;
/// this view only shows its result.
struct NewDatabaseSheet: View {
    let onContinue: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var confirmation = ""
    @State private var problem: NewMasterPassword.Problem?

    #if os(iOS)
    private enum Field: Hashable { case password, confirmation }
    @FocusState private var focusedField: Field?
    #endif

    private static let warning =
        "If you forget this master password, your data is gone. There is no way to recover it."

    var body: some View {
        sheetContent
            .onChange(of: password) { problem = nil }
            .onChange(of: confirmation) { problem = nil }
    }

    @ViewBuilder
    private var sheetContent: some View {
        #if os(iOS)
        NavigationStack {
            Form {
                Section {
                    SecureField("Master password", text: $password)
                        .textContentType(.newPassword)
                        .focused($focusedField, equals: .password)
                        .submitLabel(.next)
                        .onSubmit { focusedField = .confirmation }
                    SecureField("Confirm master password", text: $confirmation)
                        .textContentType(.newPassword)
                        .focused($focusedField, equals: .confirmation)
                        .submitLabel(.go)
                        .onSubmit(submit)
                } footer: {
                    VStack(alignment: .leading, spacing: 8) {
                        if let problem {
                            Text(message(for: problem))
                                .foregroundStyle(.errorText)
                                .task(id: problem) { announce(message(for: problem)) }
                        }
                        Text(Self.warning)
                    }
                }
            }
            .navigationTitle("New Database")
            .navigationBarTitleDisplayMode(.inline)
            .task { focusedField = .password }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Continue", role: .confirm, action: submit)
                }
            }
        }
        #else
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
            Text(Self.warning)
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
        #endif
    }

    private func submit() {
        problem = NewMasterPassword.validate(password, confirmation: confirmation)
        guard problem == nil else {
            #if os(iOS)
            focusedField = problem == .empty ? .password : .confirmation
            #endif
            return
        }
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

    #if os(iOS)
    private enum Field: Hashable { case current, new, confirmation }
    @FocusState private var focusedField: Field?
    #endif

    private static let warning =
        "If you forget this master password, your data is gone. There is no way to recover it."

    var body: some View {
        sheetContent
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

    #if os(iOS)
    private var sheetContent: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("Current master password", text: $current)
                        .focused($focusedField, equals: .current)
                        .submitLabel(.next)
                        .onSubmit { focusedField = .new }
                } footer: {
                    if problem == nil, let failure = session.passwordChangeProblem,
                        failure.isCurrentPassword
                    {
                        failureText(failure.message)
                    }
                }
                Section {
                    SecureField("New master password", text: $new)
                        .textContentType(.newPassword)
                        .focused($focusedField, equals: .new)
                        .submitLabel(.next)
                        .onSubmit { focusedField = .confirmation }
                    SecureField("Confirm new master password", text: $confirmation)
                        .textContentType(.newPassword)
                        .focused($focusedField, equals: .confirmation)
                        .submitLabel(.go)
                        .onSubmit(submit)
                } footer: {
                    VStack(alignment: .leading, spacing: 8) {
                        if let problem {
                            failureText(message(for: problem))
                        } else if let failure = session.passwordChangeProblem,
                            !failure.isCurrentPassword
                        {
                            failureText(failure.message)
                        }
                        if session.isChangingPassword {
                            HStack(spacing: 8) {
                                ProgressView()
                                Text("Changing master password…")
                            }
                        }
                        Text(Self.warning)
                    }
                }
            }
            .disabled(session.isChangingPassword)
            .onChange(of: session.isChangingPassword) { _, isChanging in
                // On the next turn: the fields are still disabled in this one and refuse focus.
                if !isChanging { Task { focusFailedField() } }
            }
            // The menu's whole name does not fit between the buttons on a small iPhone.
            .navigationTitle("Master Password")
            .navigationBarTitleDisplayMode(.inline)
            .task { focusedField = .current }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                        .disabled(session.isChangingPassword)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Change", role: .confirm, action: submit)
                        .disabled(session.isChangingPassword)
                }
            }
        }
    }

    private func failureText(_ message: String) -> some View {
        Text(message)
            .foregroundStyle(.errorText)
            .task(id: message) { announce(message) }
    }

    /// Goes back to the current password when that is what was missing or wrong.
    private func focusFailedField() {
        if session.passwordChangeProblem?.isCurrentPassword == true { focusedField = .current }
    }
    #else
    private var sheetContent: some View {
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
            } else if let message = session.passwordChangeProblem?.message {
                Text(message)
                    .foregroundStyle(.errorText)
                    .fixedSize(horizontal: false, vertical: true)
                    .task(id: message) { announce(message) }
            }
            Text(Self.warning)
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
    }
    #endif

    private func clearProblems() {
        problem = nil
        session.clearPasswordChangeProblem()
    }

    private func submit() {
        guard !session.isChangingPassword else { return }
        problem = NewMasterPassword.validate(new, confirmation: confirmation)
        guard problem == nil else {
            #if os(iOS)
            focusedField = problem == .empty ? .new : .confirmation
            #endif
            return
        }
        session.changePassword(current: current, new: new)
        #if os(iOS)
        focusFailedField()  // A missing one is known at once.
        #endif
    }

    private func message(for problem: NewMasterPassword.Problem) -> String {
        switch problem {
        case .empty: "Enter a new master password."
        case .mismatch: "The two new passwords do not match."
        }
    }
}
