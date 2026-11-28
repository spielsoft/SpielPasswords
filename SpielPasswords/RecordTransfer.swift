import CoreTransferable
import Foundation
import SpielPasswordsCore
import UniformTypeIdentifiers

extension UTType {
    /// The private type of a drag of records between windows. Declared in `Config/Info.plist`
    /// (exported, conforming to `public.data`) with an identifier built from the bundle ID
    /// prefix, so it means nothing to any other app.
    nonisolated static let spielRecords: UTType = {
        guard let identifier = Bundle.main.object(forInfoDictionaryKey: "SPRecordTransferTypeIdentifier") as? String,
              !identifier.isEmpty else {
            preconditionFailure("Info.plist is missing SPRecordTransferTypeIdentifier; check Config/Shared.xcconfig is applied to the target.")
        }
        return UTType(exportedAs: identifier)
    }()
}

/// What a drag of records, and the record clipboard, carry: which database the records are
/// in and their ids, and nothing else. The target resolves the ids through `AppState`, so no
/// account name, user name, password, or note is ever put on a pasteboard.
struct RecordTransfer: Codable, Equatable, Transferable {
    /// The source window's session (`DatabaseSession.id`).
    let sourceID: UUID
    let recordIDs: [Record.ID]

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .spielRecords)
    }
}
