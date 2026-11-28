import SpielPasswordsCore
import SwiftUI
import UniformTypeIdentifiers

/// The right-hand pane in edit mode (`DESIGN.md` → Detail, edit mode). It edits the draft the
/// session holds. A field is saved when it loses focus (the session's `saveEdit()`, which
/// writes through `Vault.save`), a login is saved as it is added, removed, or moved, and Done
/// and Cancel call the session.
///
/// On the Mac the layout is view mode's with editors in place of text, and the keyboard has
/// ⌘Return for Done, ⌘. for Cancel, and Escape for putting back the field being typed in; ⌘E
/// and ⌘S are on the Database menu. On iOS it is `CompactRecordEditView`, a form with Cancel
/// and Done in the navigation bar.
struct RecordEditView: View {
    @Binding var draft: RecordDraft
    let session: DatabaseSession

    /// The window's undo manager, which holds the saved changes as undo steps
    /// (`DatabaseSession.environmentUndoManager`).
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        Group {
            #if os(iOS)
            CompactRecordEditView(draft: $draft, session: session)
            #else
            gridEditor
            #endif
        }
        .onAppear { session.environmentUndoManager = undoManager }
    }

    #if os(macOS)
    @FocusState private var focus: RecordDraft.Field?

    private var gridEditor: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                titleRow
                if session.editChangedElsewhere { EditConflictNote() }
                field("Account Name") {
                    TextField("Account Name", text: $draft.accountName)
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.large)
                        .focused($focus, equals: .name)
                        .onSubmit { session.saveEdit(attemptingName: true) }
                    if let problem = session.shownEditNameProblem {
                        Text(problem.message)
                            .font(.caption)
                            .foregroundStyle(.errorText)
                            .task(id: problem.message) { announce(problem.message) }
                    }
                }
                field("Website URL") {
                    TextField("Website URL", text: $draft.websiteURL)
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.large)
                        .autocorrectionDisabled()
                        .focused($focus, equals: .url)
                        .onSubmit { session.saveEdit() }
                }
                .disabled(!session.allowsEditingOtherFields)
                loginsEditor
                    .disabled(!session.allowsEditingOtherFields)
                field("Notes") {
                    // Return is a new line here; the notes are saved when focus leaves them.
                    TextEditor(text: $draft.notes)
                        .focused($focus, equals: .notes)
                        .accessibilityLabel("Notes")
                        .font(.body)
                        .autocorrectionDisabled()
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .frame(minHeight: 140)
                        .background(.background, in: .rect(cornerRadius: 7))
                        .overlay { RoundedRectangle(cornerRadius: 7).stroke(.separator) }
                }
                .disabled(!session.allowsEditingOtherFields)
            }
            .frame(maxWidth: 760, alignment: .leading)
            .padding(.horizontal, 40)
            .padding(.top, 28)
            .padding(.bottom, 36)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // A new record opens with the account name ready to type. The view is recreated
        // for each draft, so this runs once per New Record.
        .task { if draft.isNew { focus = .name } }
        .onChange(of: session.nameFocusRequest) { focus = .name }
        // A field is saved when focus leaves it, whether by Tab or a click on another field.
        // Only the field being typed in can differ from what is saved, so this saves that
        // one; with nothing different it writes nothing.
        .onChange(of: focus) { old, field in
            session.focusedEditField = field
            session.saveEdit(attemptingName: old == .name)
        }
        // Escape puts back the saved value of the field being typed in.
        .onExitCommand { session.revertFocusedEditField() }
        .onKeyPress(.escape) {
            guard focus != nil else { return .ignored }
            session.revertFocusedEditField()
            return .handled
        }
    }

    // MARK: Title

    private var titleRow: some View {
        HStack(spacing: 8) {
            Text(draft.isNew ? "New Record" : "Edit Record")
                .font(.title2.weight(.bold))
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            Button("Cancel") { session.cancelEditing() }
                .keyboardShortcut(".", modifiers: .command)
                .help("Put the record back as it was before editing (⌘.)")
            Button("Done") { session.finishEditing() }
                .keyboardShortcut(.return, modifiers: .command)
                .buttonStyle(.borderedProminent)
                .help("Finish editing (⌘Return)")
        }
    }

    private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content)
        -> some View
    {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondaryText)
                // The control under it carries the same label.
                .accessibilityHidden(true)
            content()
        }
    }

    // MARK: Logins

    private var loginsEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    Color.clear.frame(width: Self.handleWidth)
                    headerCell("User Name")
                    headerCell("Password")
                        .overlay(alignment: .leading) { columnRule }
                    headerCell("Info")
                        .overlay(alignment: .leading) { columnRule }
                    Color.clear.frame(width: Self.removeWidth)
                }
                .background(.quinary)
                if draft.logins.isEmpty {
                    Divider()
                    Text("No logins")
                        .font(.callout)
                        .foregroundStyle(.secondaryText)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                ForEach($draft.logins) { $row in
                    let index = draft.logins.firstIndex { $0.id == row.id } ?? 0
                    Divider()
                    LoginEditRow(
                        row: $row,
                        number: index + 1,
                        count: draft.logins.count,
                        focus: $focus,
                        onSubmit: { session.saveEdit() },
                        onRemove: {
                            draft.logins.removeAll { $0.id == row.id }
                            session.saveEdit()
                        },
                        onMove: { moveLogin($0, to: row.id) },
                        moveUp: index > 0
                            ? { moveLogin(row.id, to: draft.logins[index - 1].id) } : nil,
                        moveDown: index < draft.logins.count - 1
                            ? { moveLogin(row.id, to: draft.logins[index + 1].id) } : nil)
                }
            }
            .clipShape(.rect(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).stroke(.separator) }

            Button {
                draft.logins.append(RecordDraft.LoginRow(userName: "", password: "", info: ""))
                session.saveEdit()
            } label: {
                Label("Add Login", systemImage: "plus")
            }
            .buttonStyle(.borderless)
            .help("Add a login")
        }
    }

    /// Reorders the logins and saves the new order. Returns whether anything moved.
    private func moveLogin(_ moving: RecordDraft.LoginRow.ID, to target: RecordDraft.LoginRow.ID)
        -> Bool
    {
        guard draft.moveLogin(moving, to: target) else { return false }
        session.saveEdit()
        return true
    }

    fileprivate static let handleWidth: CGFloat = 36
    fileprivate static let removeWidth: CGFloat = 44

    private func headerCell(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondaryText)
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            // Each field below says which login and which field it is.
            .accessibilityHidden(true)
    }

    private var columnRule: some View {
        Rectangle().fill(.separator).frame(width: 1)
    }
    #endif
}

/// Shown when a change made elsewhere reached the record while it is open here
/// (`DatabaseSession.editChangedElsewhere`). The fields show the changed record, except the one
/// being typed in, and the edit's undo history starts again from it.
struct EditConflictNote: View {
    private let text =
        "This record was changed elsewhere while you were editing. The fields show the changed version."

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.callout)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(.yellow.opacity(0.2), in: .rect(cornerRadius: 8))
            // One element, read as a warning, and announced when it appears.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Warning: \(text)")
            .task { announce("Warning: \(text)") }
    }
}

#if os(macOS)

/// What a login row's drag handle carries: the row's id, which only means something inside
/// this window. Declared `nonisolated` because `Transferable` is not main-actor isolated.
private nonisolated struct LoginDragItem: Codable, Transferable {
    let id: UUID

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .json)
    }
}

/// One editable login: a drag handle, user name, password, and info fields (the password in
/// a monospaced font, never masked), and a remove button. Only the handle starts a drag;
/// dropping on any row moves the dragged login there.
private struct LoginEditRow: View {
    @Binding var row: RecordDraft.LoginRow
    let number: Int
    /// How many logins the record has, for "Login 2 of 3".
    let count: Int
    let focus: FocusState<RecordDraft.Field?>.Binding
    /// Return in a field saves it.
    let onSubmit: () -> Void
    let onRemove: () -> Void
    /// Moves the dragged login here; false when nothing moved.
    let onMove: (RecordDraft.LoginRow.ID) -> Bool
    /// Move this login one place up or down; nil at the top or bottom.
    let moveUp: (() -> Void)?
    let moveDown: (() -> Void)?

    @State private var isDropTarget = false

    var body: some View {
        HStack(spacing: 0) {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.secondaryText)
                .frame(width: RecordEditView.handleWidth, height: 44)
                .contentShape(.rect)
                .draggable(LoginDragItem(id: row.id)) {
                    Text(row.userName.isEmpty ? "Login \(number)" : row.userName)
                        .padding(6)
                }
                .help("Drag to reorder")
                .accessibilityLabel("Reorder login \(number)")
                .accessibilityHint("Drag, or use the actions to move it up or down")
                // VoiceOver cannot drag the handle as easily as a pointer can, so the
                // same moves are offered as actions.
                .accessibilityAction(named: "Move up") { moveUp?() }
                .accessibilityAction(named: "Move down") { moveDown?() }
            TextField("User name", text: $row.userName)
                .labelsHidden()
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
                .focused(focus, equals: .userName(row.id))
                .onSubmit(onSubmit)
                .padding(.horizontal, 8)
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 44)
                .accessibilityLabel("User name, login \(number)")
            TextField("Password", text: $row.password)
                .labelsHidden()
                .textFieldStyle(.plain)
                .font(.body.monospaced())
                .autocorrectionDisabled()
                .focused(focus, equals: .password(row.id))
                .onSubmit(onSubmit)
                .padding(.horizontal, 14)
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 44)
                .overlay(alignment: .leading) { Rectangle().fill(.separator).frame(width: 1) }
                .accessibilityLabel("Password, login \(number)")
            TextField("Info", text: $row.info, prompt: Text("Info"))
                .labelsHidden()
                .textFieldStyle(.plain)
                .focused(focus, equals: .info(row.id))
                .onSubmit(onSubmit)
                .padding(.horizontal, 14)
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 44)
                .overlay(alignment: .leading) { Rectangle().fill(.separator).frame(width: 1) }
                .accessibilityLabel("Info, login \(number)")
            Button(action: onRemove) {
                Image(systemName: "minus.circle")
                    .foregroundStyle(.errorText)
                    .frame(width: RecordEditView.removeWidth, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Remove login \(number)")
            .accessibilityLabel("Remove login \(number)")
        }
        // The row is a group, "Login 2 of 3", with its fields inside.
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Login \(number) of \(count)")
        .background(isDropTarget ? Color.accentColor.opacity(0.15) : Color.clear)
        .dropDestination(for: LoginDragItem.self) { items, _ in
            guard let item = items.first else { return false }
            return onMove(item.id)
        } isTargeted: { isDropTarget = $0 }
    }
}
#endif
