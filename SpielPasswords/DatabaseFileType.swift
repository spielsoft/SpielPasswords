import Foundation
import UniformTypeIdentifiers

/// The database file type, for the Mac's Save panel and for iOS's file importer and exporter.
enum DatabaseFileType {
    nonisolated static let filenameExtension = "splpwd"

    /// Declared in `Config/Info.plist`, so the system knows the `.splpwd` extension
    /// and the pickers can filter by it. The identifier stays fixed when the bundle ID moves.
    nonisolated static let utType: UTType = {
        guard let identifier = Bundle.main.object(forInfoDictionaryKey: "SPDatabaseTypeIdentifier") as? String,
              !identifier.isEmpty else {
            preconditionFailure("Info.plist is missing SPDatabaseTypeIdentifier; check Config/Shared.xcconfig is applied to the target.")
        }
        return UTType(exportedAs: identifier)
    }()
}
