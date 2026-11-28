#if os(iOS)
import SpielPasswordsCore
import SwiftUI

/// The record pane in edit mode on iOS (`DESIGN.md` → iOS → Edit), at every width: an
/// inset-grouped form in the shape of `RecordDetailView`'s cards, with Cancel and Done in the
/// navigation bar. It edits the draft the session holds. A field is saved when focus leaves it
/// (the keyboard moves to another field or is dismissed), and a login as it is added, removed,
/// or moved; Done and Cancel call the session, as on the Mac.
///
/// The logins are the rows of one "Logins" section, each a card with its three fields stacked,
/// because a list can reorder rows but not sections. The list is always in edit mode, so each
/// login shows the system's delete control and reorder handle, as in Contacts.
struct CompactRecordEditView: View {
    @Binding var draft: RecordDraft
    let session: DatabaseSession

    @FocusState private var focus: RecordDraft.Field?

    var body: some View {
        List {
            if session.editChangedElsewhere {
                Section {
                    EditConflictNote()
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            }
            Section {
                EditField("Account Name") {
                    TextField("Account Name", text: $draft.accountName, prompt: Text(""))
                        .focused($focus, equals: .name)
                        .onSubmit { session.saveEdit(attemptingName: true) }
                }
                if let problem = session.shownEditNameProblem {
                    Text(problem.message)
                        .font(.caption)
                        .foregroundStyle(.errorText)
                        .task(id: problem.message) { announce(problem.message) }
                }
            }
            Section {
                EditField("Website URL") {
                    TextField("Website URL", text: $draft.websiteURL, prompt: Text(""))
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focus, equals: .url)
                        .onSubmit { session.saveEdit() }
                }
            }
            .disabled(!session.allowsEditingOtherFields)
            loginsSection
                .disabled(!session.allowsEditingOtherFields)
            Section("Notes") {
                // Return is a new line here; the notes are saved when the keyboard leaves them.
                TextField("Notes", text: $draft.notes, prompt: Text(""), axis: .vertical)
                    .lineLimit(5...)
                    .autocorrectionDisabled()
                    .focused($focus, equals: .notes)
            }
            .disabled(!session.allowsEditingOtherFields)
        }
        .listStyle(.insetGrouped)
        // Always editing: the delete controls and reorder handles of the logins.
        .environment(\.editMode, .constant(.active))
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // Cancel puts the record back as it was when the edit began.
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel", role: .cancel) { session.cancelEditing() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Done", role: .confirm) { session.finishEditing() }
            }
        }
        // A new record opens with the account name ready to type. The view is recreated
        // for each draft, so this runs once per New Record.
        .task { if draft.isNew { focus = .name } }
        .onChange(of: session.nameFocusRequest) { focus = .name }
        // A field is saved when the keyboard leaves it: for another field, or dismissed. Only
        // the field being typed in can differ from what is saved, so this saves that one;
        // with nothing different it writes nothing.
        .onChange(of: focus) { old, field in
            session.focusedEditField = field
            session.saveEdit(attemptingName: old == .name)
        }
    }

    /// "New Record", or the account name as typed ("Edit Record" while it is empty).
    private var title: String {
        if draft.isNew { return "New Record" }
        return draft.accountName.isEmpty ? "Edit Record" : draft.accountName
    }

    // MARK: Logins

    private var loginsSection: some View {
        Section("Logins") {
            if draft.logins.isEmpty {
                Text("No logins")
                    .foregroundStyle(.secondaryText)
            }
            ForEach($draft.logins) { $row in
                LoginEditCard(
                    row: $row,
                    number: (draft.logins.firstIndex { $0.id == row.id } ?? 0) + 1,
                    count: draft.logins.count,
                    focus: $focus,
                    onSubmit: { session.saveEdit() })
            }
            .onDelete {
                draft.logins.remove(atOffsets: $0)
                session.saveEdit()
            }
            .onMove {
                draft.logins.move(fromOffsets: $0, toOffset: $1)
                session.saveEdit()
            }
            Button {
                draft.logins.append(RecordDraft.LoginRow(userName: "", password: "", info: ""))
                session.saveEdit()
            } label: {
                Label {
                    Text("Add Login")
                } icon: {
                    Image(systemName: "plus.circle.fill")
                        .symbolRenderingMode(.multicolor)
                        .foregroundStyle(.green)
                }
            }
        }
    }
}

/// A field with its label above it, as the detail card shows a value. The control carries
/// the same label for VoiceOver.
private struct EditField<Content: View>: View {
    let title: String
    let accessibilityLabel: String
    @ViewBuilder let content: Content

    init(
        _ title: String, accessibilityLabel: String? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.accessibilityLabel = accessibilityLabel ?? title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondaryText)
                .accessibilityHidden(true)
            content
                .accessibilityLabel(accessibilityLabel)
        }
    }
}

/// One login as a row: "Login 1 of 3" when there are several, then the user name, password
/// (monospaced, never masked), and info fields stacked. The row's reorder handle and delete
/// control come from the list's edit mode.
private struct LoginEditCard: View {
    @Binding var row: RecordDraft.LoginRow
    let number: Int
    let count: Int
    let focus: FocusState<RecordDraft.Field?>.Binding
    /// Return in a field saves it.
    let onSubmit: () -> Void

    /// "login 2 of 3", only when there is more than one to tell apart.
    private var position: String? { count > 1 ? "login \(number) of \(count)" : nil }

    private func spoken(_ name: String) -> String {
        position.map { "\(name), \($0)" } ?? name
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if count > 1 {
                Text("Login \(number) of \(count)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondaryText)
                    .accessibilityHidden(true)
            }
            EditField("User Name", accessibilityLabel: spoken("User name")) {
                TextField("User Name", text: $row.userName, prompt: Text(""))
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused(focus, equals: .userName(row.id))
                    .onSubmit(onSubmit)
            }
            Divider()
            EditField("Password", accessibilityLabel: spoken("Password")) {
                TextField("Password", text: $row.password, prompt: Text(""))
                    .font(.body.monospaced())
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused(focus, equals: .password(row.id))
                    .onSubmit(onSubmit)
            }
            Divider()
            EditField("Info", accessibilityLabel: spoken("Info")) {
                TextField("Info", text: $row.info, prompt: Text(""))
                    .focused(focus, equals: .info(row.id))
                    .onSubmit(onSubmit)
            }
        }
        .padding(.vertical, 4)
    }
}
#endif
