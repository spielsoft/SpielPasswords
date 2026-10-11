#if os(macOS)
import SpielPasswordsCore
import SwiftUI
import UniformTypeIdentifiers

/// The right-hand pane in edit mode (`DESIGN.md` → Detail, edit mode): the same layout as
/// view mode with editors in place of text. It edits the draft the session holds and does not
/// save anything itself; Done and Cancel call the session, which saves through `Vault.save`.
///
/// Keyboard: ⌘Return is Done and Escape is Cancel. ⌘E and ⌘S are on the Database menu.
struct RecordEditView: View {
    @Binding var draft: RecordDraft
    let session: DatabaseSession
    /// False while the search field has focus, so that Escape clears the search instead of
    /// discarding the edit.
    let cancelShortcutEnabled: Bool

    @FocusState private var isNameFocused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                titleRow
                if let conflict = session.editConflict {
                    conflictNote(conflict)
                }
                field("Account Name") {
                    TextField("Account Name", text: $draft.accountName)
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.large)
                        .focused($isNameFocused)
                    if let problem = draft.nameProblem {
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
                }
                loginsEditor
                field("Notes") {
                    TextEditor(text: $draft.notes)
                        .accessibilityLabel("Notes")
                        .font(.body)
                        .autocorrectionDisabled()
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .frame(minHeight: 140)
                        .background(.background, in: .rect(cornerRadius: 7))
                        .overlay { RoundedRectangle(cornerRadius: 7).stroke(.separator) }
                }
            }
            .frame(maxWidth: 760, alignment: .leading)
            .padding(.horizontal, 40)
            .padding(.top, 28)
            .padding(.bottom, 36)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // A new record opens with the account name ready to type. The view is recreated
        // for each draft, so this runs once per New Record.
        .task { if draft.isNew { isNameFocused = true } }
        .onChange(of: session.nameFocusRequest) { isNameFocused = true }
        .onChange(of: draft.accountName) { draft.nameProblem = nil }
    }

    // MARK: Title

    private var titleRow: some View {
        HStack(spacing: 8) {
            Text(draft.isNew ? "New Record" : "Edit Record")
                .font(.title2.weight(.bold))
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            Button("Cancel") { session.cancelEditing() }
                .keyboardShortcut(.cancelAction)
                .disabled(!cancelShortcutEnabled)
                .help("Discard the changes (Escape)")
            Button("Done") { session.finishEditing() }
                .keyboardShortcut(.return, modifiers: .command)
                .buttonStyle(.borderedProminent)
                .help("Save the record (⌘Return)")
        }
    }

    /// Shown when a change made elsewhere reached the record while it is open here. The
    /// draft is untouched. Done saves the draft's version when it has changes (it wins by
    /// the merge rule), and with none leaves the record as it is now.
    private func conflictNote(_ conflict: DatabaseSession.EditConflict) -> some View {
        let text = switch (conflict, draft.hasChanges) {
        case (.changed, true):
            "This record was changed elsewhere while you were editing. Done saves your version."
        case (.changed, false):
            "This record was changed elsewhere while you were editing. Done keeps the changed version."
        case (.deleted, true):
            "This record was deleted elsewhere while you were editing. Done recreates it."
        case (.deleted, false):
            "This record was deleted elsewhere while you were editing. Done leaves it deleted."
        }
        return Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.callout)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(.yellow.opacity(0.2), in: .rect(cornerRadius: 8))
            // One element, read as a warning, and announced when it appears or changes.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Warning: \(text)")
            .task(id: text) { announce("Warning: \(text)") }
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
                        onRemove: { draft.logins.removeAll { $0.id == row.id } },
                        onMove: { draft.moveLogin($0, to: row.id) },
                        moveUp: index > 0
                            ? { draft.moveLogin(row.id, to: draft.logins[index - 1].id) } : nil,
                        moveDown: index < draft.logins.count - 1
                            ? { draft.moveLogin(row.id, to: draft.logins[index + 1].id) } : nil)
                }
            }
            .clipShape(.rect(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).stroke(.separator) }

            Button {
                draft.logins.append(RecordDraft.LoginRow(userName: "", password: "", info: ""))
            } label: {
                Label("Add Login", systemImage: "plus")
            }
            .buttonStyle(.borderless)
            .help("Add a login")
        }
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
}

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
    let onRemove: () -> Void
    let onMove: (RecordDraft.LoginRow.ID) -> Void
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
                .padding(.horizontal, 8)
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 44)
                .accessibilityLabel("User name, login \(number)")
            TextField("Password", text: $row.password)
                .labelsHidden()
                .textFieldStyle(.plain)
                .font(.body.monospaced())
                .autocorrectionDisabled()
                .padding(.horizontal, 14)
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 44)
                .overlay(alignment: .leading) { Rectangle().fill(.separator).frame(width: 1) }
                .accessibilityLabel("Password, login \(number)")
            TextField("Info", text: $row.info, prompt: Text("Info"))
                .labelsHidden()
                .textFieldStyle(.plain)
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
            onMove(item.id)
            return true
        } isTargeted: { isDropTarget = $0 }
    }
}
#endif
