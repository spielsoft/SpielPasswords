import Foundation
import SpielPasswordsCore

/// The working copy of a record while it is being edited (`DESIGN.md` → Detail, edit mode):
/// what the fields show. The edit's rules, and what has been saved, are the core's
/// (`RecordEdit`); the draft holds the live text.
///
/// A `Login` has no identity of its own, and two logins can be identical, so each login in
/// the draft is wrapped in a row with an `id` for `ForEach` and for drag and drop. `record`
/// maps back to a plain `Record`; what is dropped or stamped on save is the core's
/// (`Vault.save`).
struct RecordDraft: Equatable {
    struct LoginRow: Identifiable, Equatable {
        let id: UUID
        var userName: String
        var password: String
        var info: String
        /// The login as last saved, which Escape puts back into the field being typed in.
        var saved: Login

        init(id: UUID = UUID(), userName: String, password: String, info: String) {
            self.id = id
            self.userName = userName
            self.password = password
            self.info = info
            saved = Login(userName: userName, password: password, info: info)
        }

        var login: Login { Login(userName: userName, password: password, info: info) }
        var isEmpty: Bool { userName.isEmpty && password.isEmpty && info.isEmpty }
    }

    /// A field of the edit pane, for the focus and for Escape.
    enum Field: Hashable {
        case name, url, notes
        case userName(LoginRow.ID), password(LoginRow.ID), info(LoginRow.ID)
    }

    /// The record as it was when editing began. Supplies `id`, `created`, and `modified`.
    let baseline: Record
    /// True for a record made by New Record, which the pane titles "New Record" and opens
    /// with the account name focused.
    let isNew: Bool
    var accountName: String
    var websiteURL: String
    var logins: [LoginRow]
    var notes: String

    init(_ record: Record, isNew: Bool = false) {
        baseline = record
        self.isNew = isNew
        accountName = record.accountName
        websiteURL = record.websiteURL
        logins = record.logins.map {
            LoginRow(userName: $0.userName, password: $0.password, info: $0.info)
        }
        notes = record.notes
    }

    var id: Record.ID { baseline.id }

    var record: Record {
        Record(
            id: baseline.id,
            accountName: accountName,
            websiteURL: websiteURL,
            logins: logins.map(\.login),
            notes: notes,
            created: baseline.created,
            modified: baseline.modified)
    }

    /// Moves the login `moving` to where the login `target` stands: a login dragged down
    /// lands after `target`, one dragged up lands before it. Returns whether anything moved:
    /// false when the two are the same login or either is not in the draft.
    @discardableResult
    mutating func moveLogin(_ moving: LoginRow.ID, to target: LoginRow.ID) -> Bool {
        guard moving != target,
            let from = logins.firstIndex(where: { $0.id == moving }),
            let to = logins.firstIndex(where: { $0.id == target })
        else { return false }
        logins.insert(logins.remove(at: from), at: to)
        return true
    }

    /// Notes that what the fields show has been saved: Escape now puts back these logins.
    mutating func markSaved() {
        for index in logins.indices { logins[index].saved = logins[index].login }
    }

    /// Puts the fields to `record`, as after an undo, a redo, or a change from elsewhere.
    /// The field `typing` keeps its text. Rows keep their ids by position, so the fields
    /// stay where they are; empty logins at the end stay on screen.
    mutating func apply(_ record: Record, keeping typing: Field?) {
        if typing != .name { accountName = record.accountName }
        if typing != .url { websiteURL = record.websiteURL }
        if typing != .notes { notes = record.notes }

        var rows = record.logins.enumerated().map { index, login in
            LoginRow(
                id: index < logins.count ? logins[index].id : UUID(),
                userName: login.userName, password: login.password, info: login.info)
        }
        // The row being typed in keeps its text in that one field.
        if let typing, let row = loginRow(for: typing),
            let index = logins.firstIndex(where: { $0.id == row })
        {
            if index < rows.count {
                switch typing {
                case .userName: rows[index].userName = logins[index].userName
                case .password: rows[index].password = logins[index].password
                case .info: rows[index].info = logins[index].info
                default: break
                }
            } else {
                var kept = logins[index]
                kept.saved = Login(userName: "", password: "", info: "")
                rows.append(kept)
            }
        }
        let trailingEmpty = logins.reversed().prefix { $0.isEmpty }.reversed()
        for row in trailingEmpty where !rows.contains(where: { $0.id == row.id }) {
            rows.append(row)
        }
        logins = rows
    }

    /// Puts back the saved value of `field`: the last saved record's for the name, URL, and
    /// notes (`saved`), and the row's own for a login field.
    mutating func restore(_ field: Field, from saved: Record) {
        switch field {
        case .name: accountName = saved.accountName
        case .url: websiteURL = saved.websiteURL
        case .notes: notes = saved.notes
        case .userName(let id): update(id) { $0.userName = $0.saved.userName }
        case .password(let id): update(id) { $0.password = $0.saved.password }
        case .info(let id): update(id) { $0.info = $0.saved.info }
        }
    }

    private func loginRow(for field: Field) -> LoginRow.ID? {
        switch field {
        case .userName(let id), .password(let id), .info(let id): id
        default: nil
        }
    }

    private mutating func update(_ id: LoginRow.ID, _ change: (inout LoginRow) -> Void) {
        guard let index = logins.firstIndex(where: { $0.id == id }) else { return }
        change(&logins[index])
    }
}

extension AccountNameProblem {
    /// The wording shown under the account name field.
    var message: String {
        switch self {
        case .required: "Account name is required."
        case .alreadyUsed(let name): "Another record is already named “\(name)”."
        }
    }
}
