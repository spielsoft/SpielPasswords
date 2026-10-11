#if os(macOS)
import Foundation
import SpielPasswordsCore

/// The working copy of a record while it is being edited (`DESIGN.md` → Detail, edit mode).
///
/// A `Login` has no identity of its own, and two logins can be identical, so each login in
/// the draft is wrapped in a row with a fresh `id` for `ForEach` and for drag and drop.
/// `record` maps back to a plain `Record`; what is dropped or stamped on save is the core's
/// (`Vault.save`).
struct RecordDraft: Equatable {
    struct LoginRow: Identifiable, Equatable {
        let id = UUID()
        var userName: String
        var password: String
        var info: String
    }

    /// The record as it was when editing began. Supplies `id`, `created`, and `modified`,
    /// and tells whether anything was changed.
    let baseline: Record
    /// True for a record made by New Record that is not in the vault yet. Cancelling it
    /// leaves nothing behind, and Done always saves it. A lock does not discard it or save
    /// it: the draft is kept as a pending edit and reopens as a new record on unlock.
    let isNew: Bool
    /// Why Done was refused, shown under the account name field until the name changes.
    var nameProblem: AccountNameProblem?
    var accountName: String
    var websiteURL: String
    var logins: [LoginRow]
    var notes: String

    init(_ record: Record, isNew: Bool = false) {
        self.init(draft: record, baseline: record, isNew: isNew)
    }

    /// A draft that already holds `draft`'s text, measured against a separate `baseline`:
    /// how a pending edit comes back after unlocking. `baseline` supplies `id`, `created`,
    /// and `modified`, so it carries the id of `draft`.
    init(draft: Record, baseline: Record, isNew: Bool) {
        self.baseline = baseline
        self.isNew = isNew
        accountName = draft.accountName
        websiteURL = draft.websiteURL
        logins = draft.logins.map {
            LoginRow(userName: $0.userName, password: $0.password, info: $0.info)
        }
        notes = draft.notes
    }

    var id: Record.ID { baseline.id }

    var record: Record {
        Record(
            id: baseline.id,
            accountName: accountName,
            websiteURL: websiteURL,
            logins: logins.map {
                Login(userName: $0.userName, password: $0.password, info: $0.info)
            },
            notes: notes,
            created: baseline.created,
            modified: baseline.modified)
    }

    /// False when the draft still equals the record it started from, so leaving an edit
    /// untouched does not rewrite the file or change `modified`. For a new draft the
    /// baseline is the blank record, so an untouched new draft has no changes either.
    var hasChanges: Bool { record != baseline }

    /// Moves the login `moving` to where the login `target` stands: a login dragged down
    /// lands after `target`, one dragged up lands before it.
    mutating func moveLogin(_ moving: LoginRow.ID, to target: LoginRow.ID) {
        guard moving != target,
            let from = logins.firstIndex(where: { $0.id == moving }),
            let to = logins.firstIndex(where: { $0.id == target })
        else { return }
        logins.insert(logins.remove(at: from), at: to)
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
#endif
