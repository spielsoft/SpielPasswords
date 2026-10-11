#if os(macOS) && DEBUG
import Foundation
import SpielPasswordsCore

/// Debug-only sample data for checking the list: records cannot be created in the app
/// yet. Every value is obviously fake: `example.com` hosts and `sample-pass-N`
/// passwords. The ids are fixed, so adding the samples twice replaces them instead of
/// doubling the list.
enum SampleRecords {
    private struct Entry {
        let name: String
        let url: String
        let users: [String]
        let notes: String
    }

    private static let entries: [Entry] = [
        Entry(name: "1st Example Bank", url: "https://www.example.com/bank", users: ["sample.user1"], notes: "Sample note about banking."),
        Entry(name: "7 Example Mart", url: "mart.example.com", users: ["sample.user2"], notes: ""),
        Entry(name: "Acme Example Cloud", url: "https://cloud.example.com", users: ["sample.user3", "sample.admin3"], notes: "Two logins."),
        Entry(name: "Álamo Example Rentals", url: "https://www.rentals.example.com/cars", users: ["sample.user4"], notes: ""),
        Entry(name: "apple example", url: "https://apple.example.com", users: ["sample.user5"], notes: "Lowercase name sorts with the A's."),
        Entry(name: "Brave Example", url: "https://brave.example.com", users: ["sample.user6"], notes: ""),
        Entry(name: "Brightspace Example", url: "https://learn.example.com", users: ["sample.user7", "sample.second7", "sample.third7"], notes: "Three logins.\nSecond line of notes."),
        Entry(name: "Café Example", url: "https://cafe.example.com", users: ["sample.user8"], notes: "Accent in the name."),
        Entry(name: "Concur Example", url: "https://concur.example.com/login", users: ["sample.user9"], notes: "travel expense"),
        Entry(name: "Dropbox Example", url: "https://files.example.com", users: ["sample.user10"], notes: ""),
        Entry(name: "Éclair Example Bakery", url: "https://bakery.example.com", users: ["sample.user11"], notes: ""),
        Entry(name: "Émile's Example Library", url: "https://library.example.com", users: ["sample.user12"], notes: ""),
        Entry(name: "Example Airlines", url: "https://air.example.com", users: ["sample.user13", "sample.family13"], notes: "Frequent flyer sample."),
        Entry(name: "Fastmail Example", url: "https://mail.example.com", users: ["sample.user14"], notes: ""),
        Entry(name: "GitHub Example", url: "https://git.example.com", users: ["sample.user15"], notes: "Two-factor sample."),
        Entry(name: "Hulu Example", url: "https://stream.example.com", users: ["sample.user16"], notes: ""),
        Entry(name: "Insurance Example", url: "https://insure.example.com", users: ["sample.user17"], notes: ""),
        Entry(name: "Journal Example", url: "https://journal.example.com", users: ["sample.user18"], notes: ""),
        Entry(name: "Kitchen Example", url: "https://kitchen.example.com", users: ["sample.user19"], notes: ""),
        Entry(name: "Library Example", url: "https://catalog.example.com", users: ["sample.user20", "sample.kids20"], notes: ""),
        Entry(name: "Maps Example", url: "https://maps.example.com", users: ["sample.user21"], notes: ""),
        Entry(name: "Netflix Example", url: "https://video.example.com", users: ["sample.user22"], notes: ""),
        Entry(name: "Ørsted Example Energy", url: "https://energy.example.com", users: ["sample.user23"], notes: ""),
        Entry(name: "Photos Example", url: "https://photos.example.com", users: ["sample.user24"], notes: ""),
        Entry(name: "Quartz Example", url: "https://quartz.example.com", users: ["sample.user25"], notes: ""),
        Entry(name: "Reddit Example", url: "https://forum.example.com", users: ["sample.user26"], notes: ""),
        Entry(name: "Spotify Example", url: "https://music.example.com", users: ["sample.user27"], notes: ""),
        Entry(name: "Travel Example", url: "https://travel.example.com", users: ["sample.user28", "sample.work28"], notes: "Work and personal."),
        Entry(name: "Über Example Rides", url: "https://rides.example.com", users: ["sample.user29"], notes: ""),
        Entry(name: "Venmo Example", url: "https://pay.example.com", users: ["sample.user30"], notes: ""),
        Entry(name: "Wiki Example", url: "https://wiki.example.com", users: ["sample.user31"], notes: ""),
        Entry(name: "Zoom Example", url: "https://meet.example.com", users: ["sample.user32"], notes: ""),
    ]

    static func records(now: Date) -> [Record] {
        var passwordNumber = 0
        return entries.enumerated().map { index, entry in
            let logins = entry.users.map { user in
                passwordNumber += 1
                // A few logins carry an info line, the first one a long one that wraps.
                let info =
                    passwordNumber == 1
                    ? "was old.name@example.com, changed after the sample breach notice"
                    : user.hasPrefix("sample.user") ? "" : "was old.\(user)@example.com"
                return Login(
                    userName: "\(user)@example.com", password: "sample-pass-\(passwordNumber)",
                    info: info)
            }
            return Record(
                id: UUID(uuidString: String(format: "5AB1E000-0000-4000-8000-%012d", index + 1))!,
                accountName: entry.name, websiteURL: entry.url, logins: logins,
                notes: entry.notes, created: now, modified: now)
        }
    }
}

extension DatabaseSession {
    /// Needs an unlocked database that can be saved to.
    var canAddSampleRecords: Bool { isUnlocked && !isReadOnly }

    /// Debug menu: Add Sample Records. Saves the samples through `update`, so the file is
    /// written too.
    func addSampleRecords() {
        guard canAddSampleRecords else { return }
        let now = Date()
        update { vault in
            for record in SampleRecords.records(now: now) {
                vault.save(record, now: now)
            }
        }
    }
}
#endif
