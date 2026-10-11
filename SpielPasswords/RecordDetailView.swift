#if os(macOS)
import SpielPasswordsCore
import SwiftUI

/// The right-hand pane in view mode (`DESIGN.md` → Detail, view mode). It only displays
/// the record; `openableURL` and the rest are the core's. Edit opens a draft in the session
/// (`RecordEditView` shows it); its ⌘E shortcut is on the Database menu item.
struct RecordDetailView: View {
    let record: Record
    let session: DatabaseSession
    /// False for the card of a multiple selection: no Edit button, everything else as usual.
    var allowsEditing = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                titleRow
                loginsGrid
                if !record.notes.isEmpty { notes }
                dates
            }
            .frame(maxWidth: 760, alignment: .leading)
            .padding(.horizontal, 40)
            .padding(.top, 28)
            .padding(.bottom, 36)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // A fresh identity per record, so copy confirmations never carry over to another one.
        .id(record.id)
    }

    // MARK: Title

    private var titleRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(record.accountName)
                    .font(.title.weight(.bold))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                if session.duplicateIDs.contains(record.id) {
                    Text("Another record has the same name.")
                        .font(.callout)
                        .foregroundStyle(.duplicateText)
                }
                websiteLink
            }
            if allowsEditing {
                Button("Edit") { session.beginEditing() }
                    .disabled(!session.canBeginEditing)
            }
        }
    }

    /// The URL as typed: a link when `openableURL` accepts it, plain text otherwise, and
    /// nothing when empty. Either way a copy button follows it, and the context menu has
    /// "Copy Link". The copy is the normalized URL when there is one, else the text as typed,
    /// and is not concealed: a URL is not a secret.
    @ViewBuilder
    private var websiteLink: some View {
        let text = record.websiteURL
        if !text.allSatisfy(\.isWhitespace) {
            let url = record.openableURL
            CopyFeedback(value: url?.absoluteString ?? text, concealed: false) { isCopied, copy in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Group {
                        if let url {
                            Link(text, destination: url)
                        } else {
                            Text(text).foregroundStyle(.secondaryText)
                        }
                    }
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .contextMenu { Button("Copy Link", action: copy) }
                    Button(action: copy) {
                        Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                            .foregroundStyle(isCopied ? .copiedMark : .secondaryText)
                            .imageScale(.small)
                    }
                    .buttonStyle(.plain)
                    .help("Copy website URL")
                    .accessibilityLabel("Copy website URL")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: Logins

    private var loginsGrid: some View {
        Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
            GridRow {
                headerCell("User Name")
                headerCell("Password")
                    .overlay(alignment: .leading) { columnRule }
                headerCell("Info")
                    .overlay(alignment: .leading) { columnRule }
            }
            .background(.quinary)
            if record.logins.isEmpty {
                Divider().gridCellUnsizedAxes(.horizontal)
                Text("No logins")
                    .font(.callout)
                    .foregroundStyle(.secondaryText)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .gridCellColumns(3)
                    .gridColumnAlignment(.leading)
            }
            // A login has no id of its own, and two logins can be identical, so the
            // position identifies the row.
            ForEach(Array(record.logins.enumerated()), id: \.offset) { index, login in
                // "login 2 of 3", only when there is more than one to tell apart.
                let position = record.logins.count > 1
                    ? "login \(index + 1) of \(record.logins.count)" : nil
                Divider().gridCellUnsizedAxes(.horizontal)
                GridRow {
                    CopyCell(value: login.userName, field: .userName, position: position)
                    CopyCell(value: login.password, field: .password, position: position)
                        .overlay(alignment: .leading) { columnRule }
                    CopyCell(value: login.info, field: .info, position: position)
                        .overlay(alignment: .leading) { columnRule }
                }
            }
        }
        .clipShape(.rect(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).stroke(.separator) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Logins")
    }

    private func headerCell(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondaryText)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            // The cells below say what they are ("User name"), so the header would
            // only repeat itself.
            .accessibilityHidden(true)
    }

    private var columnRule: some View {
        Rectangle().fill(.separator).frame(width: 1)
    }

    // MARK: Notes and dates

    private var notes: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Notes")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondaryText)
            Text(record.notes)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        // "Notes, <text>" as one element.
        .accessibilityElement(children: .combine)
    }

    private var dates: some View {
        Text("Created \(Self.day(record.created)) · Modified \(Self.day(record.modified))")
            .font(.caption)
            .foregroundStyle(.secondaryText)
            .accessibilityLabel(
                "Created \(Self.day(record.created)), modified \(Self.day(record.modified))")
    }

    /// ISO date, such as `2019-04-02`, in the Mac's time zone so it matches the calendar day
    /// the owner saw when the record was saved.
    private static func day(_ date: Date) -> String {
        date.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
    }
}

/// The right-hand pane while two or more records are selected (`DESIGN.md` → Detail, edit
/// mode): a banner with the count and a Delete… button that asks first, like Delete Record
/// (⌘⌫), then the record clicked most recently, read-only, as the top card of a stack.
/// Two rounded rectangles behind the card, a little lower and narrower, make the stack.
struct RecordsSelectedView: View {
    let count: Int
    let focused: Record?
    let session: DatabaseSession

    var body: some View {
        VStack(spacing: 0) {
            banner
            if let focused {
                stack(of: focused)
            } else {
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var banner: some View {
        HStack(spacing: 12) {
            Text("\(count) records selected")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.secondaryText)
                .accessibilityAddTraits(.isHeader)
                .task(id: count) { announce("\(count) records selected") }
            Spacer(minLength: 8)
            Button("Delete…", role: .destructive) { session.requestDelete() }
                .disabled(!session.canDeleteRecord)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
    }

    /// Turns for the cards behind, nearest first: the farther one leans the other way, so
    /// their edges show on different sides, as in Finder's preview of several files.
    private let tilts: [Double] = [-1.5, 2]

    private func stack(of record: Record) -> some View {
        // Drawn farthest (oldest) first, so each nearer card covers part of it.
        let behind = Array(session.stackedRecords.prefix(tilts.count).enumerated().reversed())
        return ZStack(alignment: .top) {
            ForEach(behind, id: \.element.id) { index, other in
                card(of: other)
                    .saturation(0.7)
                    .brightness(-0.03)
                    .rotationEffect(.degrees(tilts[index]))
                    .allowsHitTesting(false)
                    .disabled(true)  // no keyboard focus or actions on the cards behind
                    .accessibilityHidden(true)
            }
            card(of: record)
        }
        .frame(maxWidth: 840)
        // Room for the turned cards' corners, which reach past the top card's edges.
        .padding(.horizontal, 28)
        .padding(.top, 20)
        .padding(.bottom, 28)
        .frame(maxWidth: .infinity)
    }

    /// One full-size read-only card; the cards behind and the top one share this chrome.
    private func card(of record: Record) -> some View {
        RecordDetailView(record: record, session: session, allowsEditing: false)
            .background(.background, in: .rect(cornerRadius: 12))
            .clipShape(.rect(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).stroke(.separator) }
            .shadow(color: .black.opacity(0.12), radius: 5, y: 1)
    }
}

/// The copy confirmation shared by the login cells and the website URL: `content` gets
/// whether a copy happened in the last 1.5 seconds (so it can turn its icon into a
/// checkmark) and the action that copies `value`. A repeated copy restarts that time.
private struct CopyFeedback<Content: View>: View {
    let value: String
    let concealed: Bool
    @ViewBuilder let content: (_ isCopied: Bool, _ copy: @escaping () -> Void) -> Content

    @State private var isCopied = false
    @State private var resetTask: Task<Void, Never>?

    var body: some View {
        content(isCopied, copy)
            .onDisappear { resetTask?.cancel() }
    }

    private func copy() {
        Pasteboard.copy(value, concealed: concealed)
        announce("Copied")
        isCopied = true
        resetTask?.cancel()
        resetTask = Task {
            try? await Task.sleep(for: .milliseconds(1500))
            if !Task.isCancelled { isCopied = false }
        }
    }
}

/// One user name, password, or info cell: the value as selectable text, so part of it can
/// be selected and copied with ⌘C, and a borderless copy button at the trailing end that
/// copies the whole value. The button's icon turns into a checkmark for about 1.5 seconds
/// (`CopyFeedback`). Long values wrap, breaking inside a word if they must, so the grid
/// keeps its columns. An empty value shows nothing and has no copy button.
private struct CopyCell: View {
    enum Field {
        case userName, password, info

        var name: String {
            switch self {
            case .userName: "User name"
            case .password: "Password"
            case .info: "Info"
            }
        }

        var copyHelp: String {
            switch self {
            case .userName: "Copy user name"
            case .password: "Copy password"
            case .info: "Copy info"
            }
        }
    }

    let value: String
    let field: Field
    /// "login 2 of 3" when the record has several logins, for VoiceOver.
    var position: String?

    private func spoken(_ text: String) -> String {
        guard let position else { return text }
        return "\(text), \(position)"
    }

    var body: some View {
        CopyFeedback(value: value, concealed: true) { isCopied, copy in
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(value)
                    .font(field == .password ? .body.monospaced() : .body)
                    .textSelection(.enabled)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    // The value is what the cell shows (passwords are shown, not masked),
                    // so reading it reveals nothing more than the screen does.
                    .accessibilityLabel(spoken(field.name))
                    .accessibilityValue(value.isEmpty ? "Empty" : value)
                if !value.isEmpty {
                    Button(action: copy) {
                        Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                            .foregroundStyle(isCopied ? .copiedMark : .secondaryText)
                            .imageScale(.small)
                    }
                    .buttonStyle(.borderless)
                    .help(field.copyHelp)
                    .accessibilityLabel(spoken(field.copyHelp))
                }
            }
            .padding(.leading, 14)
            .padding(.trailing, 12)
            .padding(.vertical, 8)
            .frame(minHeight: 44, alignment: .topLeading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
#endif
