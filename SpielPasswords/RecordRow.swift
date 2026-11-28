import SpielPasswordsCore
import SwiftUI

/// One row of the list. A record whose name another record shares gets a light pink
/// background, as BibDesk shows duplicates, and VoiceOver reads "Duplicate name". A selected
/// row keeps the system highlight alone, so selection stays clear; the detail pane says the
/// name is shared. On the Mac the row draws the tint itself; on iOS the list does, as the
/// row's background (`listRowBackground(isDuplicate:isSelected:)`).
struct RecordRow: View {
    let record: Record
    let isDuplicate: Bool
    let isSelected: Bool

    /// Pink that reads on both the light and the dark sidebar.
    private static let duplicateTint = Color.pink.opacity(0.2)

    /// "<name>, <host>", with the host left out when the record has none.
    private var spokenLabel: String {
        let host = record.displayHost
        return host.isEmpty ? record.accountName : "\(record.accountName), \(host)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(record.accountName)
                .lineLimit(1)
            let host = record.displayHost
            if !host.isEmpty {
                Text(host)
                    .font(.caption)
                    .foregroundStyle(.secondaryText)
                    .lineLimit(1)
            }
        }
        // One element for the row, so VoiceOver does not stop on the name and the host
        // separately.
        .accessibilityElement(children: .combine)
        .accessibilityLabel(spokenLabel)
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        #if os(macOS)
        // Drawn inside the row rather than with listRowBackground, which the sidebar list
        // style may ignore; padded out to the row's edges so it reads as a row tint.
        .background {
            if isDuplicate && !isSelected {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Self.duplicateTint)
                    .padding(.horizontal, -8)
                    .padding(.vertical, -2)
            }
        }
        #endif
        .tag(record.id)
        .accessibilityValue(isDuplicate ? "Duplicate name" : "")
    }

    #if os(iOS)
    /// The row's background for `listRowBackground`: the tint for a duplicate that is not
    /// selected, the list's own otherwise.
    static func listRowBackground(isDuplicate: Bool, isSelected: Bool) -> Color? {
        isDuplicate && !isSelected ? duplicateTint : nil
    }
    #endif
}
