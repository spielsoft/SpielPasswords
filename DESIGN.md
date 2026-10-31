# SpielPasswords Design

This is the decision document: what SpielPasswords is, how it stores data, and how the
interface behaves. `AGENTS.md` is the process document and does not repeat these decisions.

## Purpose

The app is a product from the start: it will be sold and distributed under
the SpielSoft developer account. It stays small on purpose. A record is a few text fields, the
owner makes up their own passwords, and copy and paste is enough on iOS. Features like password
generation, TOTP codes, browser AutoFill, and breach checks are out of scope until a
later release asks for them.

## Platform

SpielPasswords is a SwiftUI app for macOS 26+ first, then iOS 26+ from the same code. It
is Apple-only, so it uses Apple's own frameworks: CryptoKit and CommonCrypto for
encryption, the Keychain and LocalAuthentication for Touch ID and Face ID, and file
coordination for iCloud Drive. Other Spiel apps use a cross-platform toolkit; this one
does not, because its storage and unlock behavior depend on Apple services.

Code splits in two:

- `SpielPasswordsCore`, a local Swift package that holds the record model, file format,
  encryption, merge, search, and export. It has no UI code and is tested
  with `swift test`.
- The app target, which holds the SwiftUI views, the window and lock lifecycle, Keychain
  access, and file access. It calls the core and makes no data decisions of its own.

## Records

A record has these fields:

| Field | Type | Notes |
|---|---|---|
| `id` | UUID | Stable identity, used for merge. |
| `accountName` | String | Shown in the list and as the detail title. |
| `websiteURL` | String | Stored as typed. Opened in the default browser when it parses as a URL. |
| `logins` | [Login] | Ordered list, possibly empty. Each login has `userName`, `password`, and `info`, all single-line strings. `info` is free text about the login, such as a former user name; a stored login without it reads as empty. |
| `notes` | String | Multi-line, free text. |
| `created` | Date | Set once. |
| `modified` | Date | Updated on every saved edit. Drives merge. |

There are no custom fields.

One account name can cover several logins, such as several Google accounts. Each login is
its own user name, password, and info, so view mode, edit mode, search, and copy all work
on the same list. The order of the list is the order the owner sets, so the main login can sit
first. A login has no label; adding one later is an additive change to the format.

A deleted record becomes a tombstone (`id`, `deletedAt`) so that merge does not bring it
back from an older copy of the file. Tombstones are kept indefinitely; they cost a few
bytes each.

## Storage

### One file, chosen by the user

Each database lives in one file with the extension `.splpwd`. The user picks where
it lives with the standard Open and Save panels, so it can sit in iCloud Drive, a local
folder, a folder shared by several accounts on one Mac, or any synced folder. The app
remembers each open file with a security-scoped bookmark and reopens them at launch. This
needs no iCloud entitlement and works inside the App Store sandbox.

Several databases can be open at once, one per window, for example a personal and a work
database. Each window has its own lock state, search, selection, and edit. The app is not
document-based: owning the file lifecycle directly keeps locking and merging under its
control, which `NSDocument` would not. New Database, Open Database, Open Recent, and a
Finder double-click each open the database in its own window, locked; a database that is
already open just comes to the front. Closing a window closes its database; an open edit
is kept as a pending edit, as when locking. The Window menu lists the open databases.
File menu commands are New Database, Open Database, Open Recent, Close, and Show Database
in Finder.

The file is a single flat file rather than a package directory. iCloud Drive syncs each
file in a package separately, which can leave a half-updated package on another device; a
single file always arrives whole.

The `.splpwd` extension replaces `.spielpasswords`. This changes the filename convention
only: the database keeps its existing reverse-DNS type identifier, conforms to `public.data`,
and uses the same encrypted file format and document icon.

### Encryption

The file is always encrypted. It has a small plaintext header followed by the encrypted
payload.

- **Header:** magic bytes, format version, database UUID, KDF identifier and parameters
  (salt, iteration count), and the wrapped data key.
- **Data key:** a random 256-bit key that encrypts the payload with AES-256-GCM. GCM also
  detects tampering and corruption, so a damaged file fails to open instead of loading
  garbage.
- **Master password:** normalized to Unicode NFC, so the same password typed on a Mac and
  an iPhone gives the same key, then turned into a key-encryption key with
  PBKDF2-HMAC-SHA256. The key-encryption key wraps the data key with AES Key Wrap
  (RFC 3394), which also detects a wrong password.
- **Iterations:** the PBKDF2 iteration count is stored in the header and set at creation
  with CommonCrypto's `CCCalibratePBKDF`, Apple's API for this, so that unlocking takes
  about half a second on the creating Mac. It is never below 600,000. When opening, any
  count outside 1 to 50,000,000 marks the file as corrupt, so a damaged header cannot hang
  the unlock screen.
- **Header protection:** the header bytes are authenticated by the payload's AES-GCM tag,
  so changing any header byte makes the file fail to open.
- **Payload:** JSON of all records and tombstones. The whole file is rewritten on each
  save with an atomic write. At a few hundred records this takes milliseconds.

Wrapping a separate data key, instead of encrypting directly with the password-derived
key, means changing the master password only rewraps 32 bytes. It also lets Touch ID
unlock without storing the master password anywhere.

PBKDF2 ships with the OS, so the format has no third-party crypto dependency. The KDF
identifier in the header leaves room to add Argon2id later without breaking old files.

A forgotten master password means the data is gone. The app says so plainly when a
database is created.

### Unlock and lock

- The first unlock on a device uses the master password. The app then offers Touch ID
  (macOS) or Face ID (iOS); iOS can also unlock with the device's passcode, as Apple Wallet
  does. Accepting stores the data key in the Keychain under the
  database UUID, protected by the current biometric set. Enrolling a new fingerprint or
  face invalidates the item, so the master password is needed once more.
- One Touch ID unlock opens every open database that is locked and has Touch ID on, so
  after launch, Lock, or sleep a single touch unlocks all the windows. A database opened
  later asks on its own.
- The app locks when the Mac sleeps, when the screen locks, and when the app quits. On iOS
  it locks when the app goes to the background. There is no idle timer. Lock (⌘L), and
  every automatic lock, locks all open databases at once.
- Locking drops the decrypted records and the data key from memory and shows the unlock
  screen. Unlocking again returns to the record that was selected.
- An edit in progress is not saved into the database when the app locks. It is kept as a
  pending edit: the draft and whether it is a new record, encrypted with the data key and
  bound to the database UUID, in a small file in the app's own storage on this Mac.
  Unlocking reopens it in edit mode exactly as it was, so Done applies every check and
  Cancel restores the record. The file is deleted once reopened, never syncs, and opens
  only with this database's key. If it cannot be written, a manual lock is refused; a
  lock from sleep, screen lock, or quit goes ahead and says the edit was lost.

### Sync and conflicts

Sync is whatever moves the file, normally iCloud Drive. The app never talks to a server.

- The app reads and writes through `NSFileCoordinator`. Every save is a read, merge, and
  write in one coordinated operation: the app reads the file, merges any change made
  elsewhere since it last read it, writes the result, and reads it back to confirm. A save
  never overwrites a change it has not merged.
- While a database is unlocked, the app notices changes made elsewhere and merges them into
  what is open: through `NSFilePresenter`, when the app comes to the front, and with a
  light check of the file's modification date every few seconds, because changes made by
  another user account on the same Mac are not always announced. A change to the record
  being edited is noted in the edit pane; Done still saves, by the merge rule.
- When the file on disk carries a different header (the master password was changed by
  another device or account), the app adopts it. The data key is unchanged, so the open
  database keeps working, and its next save keeps the new password.
- Saving replaces the file in a way that keeps its owner-independent permissions and access
  control list, so a database shared by several accounts stays writable by all of them. To
  share a database between accounts on one Mac, put it in a folder every account can write
  to (not directly in `/Users/Shared`, whose sticky bit stops one account replacing
  another's file).
- An account that can read the file but not write it opens it read-only: viewing,
  searching, and copying work; editing, deleting, and changing the password are disabled,
  and a banner says why.
- When iCloud reports conflicting versions (`NSFileVersion`), the app decrypts each one,
  merges them, writes the result, and marks the conflicts resolved.
- **Merge rule:** combine records by `id`. When both sides have a record, the later
  `modified` wins. A tombstone wins over any copy of that record modified before its
  `deletedAt`. The rule is last write wins per record, with no field-level merge.
  Edge cases, so every device reaches the same result:
  - Two copies with the same `modified`: the copy whose encoded JSON sorts first wins.
  - A tombstone and a record at the same instant: the tombstone wins.
  - A record modified after the tombstone's `deletedAt` survives, and the tombstone is
    dropped.
  - Two tombstones for one `id`: the later `deletedAt` is kept.
- Saving happens when an edit is finished (see Interface), so long-lived unsaved state
  never exists to conflict with.
- On iOS, a file that iCloud has not downloaded yet gets a coordinated read, which starts
  the download, and the app shows a waiting state until the read finishes.

## Interface

Interactive prototypes of these screens are kept outside the repository (see `AGENTS.md`).
This section is the decision; where a prototype differs, this section wins.

### macOS window

The window is built from the system's own components and follows Apple's apps (Preview,
Messages, Mail); a custom control is used only where the system has none.

Two panes: a searchable list on the left, the selected record on the right, as a standard
split view. The list column is the system's full-height sidebar: it reaches into the title
bar and holds the window buttons, as in Preview, and the title sits at the start of the
right-hand pane. No divider lines separate the title bar, the search field, the list, or
the detail; scrolled content fades under the bars (the system's scroll edge effect), as in
Messages. The sidebar is always shown; there is no control to hide it. A + button in a bar
at the bottom of the list adds a record (New Record). The window's title is the open
database's file name with the database document icon, as in a document window; Command- or
right-clicking it shows the folder path. The record count sits in small type directly under
the search field.

```
+-----------------------------+---------------------------------------------------+
| ● ● ●              [filter] | Personal.splpwd             [Edit]        |
| [Q Search                 ] | Brave                                             |
|   280 records               | api-dashboard.search.brave.com          (link)    |
| B                           | User Name             | Password                  |
|   Brave                     | user@example.edu  [⧉] | ExamplePassword1   [⧉]    |
|   brave.com                 | second@example.edu[⧉] | ExamplePassword2   [⧉]    |
|   Brightspace               |---------------------------------------------------|
|   ...                       | Notes                                             |
|                             | free text ...                                     |
|                             |                                                   |
|                             | Created 2019-04-02 · Modified 2026-09-18          |
+-----------------------------+---------------------------------------------------+
```

**List**
- Sorted by account name, ignoring case and diacritics, with letter section headers.
  Names that start with a digit or symbol go under `#`.
- Each row shows the account name and, under it, the host part of the website URL.
- Directly under the search field, in small type, the number of records, or of matches
  while searching; it also says when the database is read-only.

**Search**
- A live filter: a case- and diacritic-insensitive substring match.
- The search field is the system's sidebar search field. A filter menu button at the top
  of the sidebar, as in Messages, picks the field searched: All Fields (default), Account
  Name, Website URL, User Name, Password, Info, or Notes. The button shows as active when the
  choice is not All Fields.
- ⌘F focuses the search field. Escape clears it.
- Saving an edit never clears the search; a record that no longer matches stays shown until
  another is chosen.

**Detail, view mode**
- The account name is the title. The website URL is a link that opens in the default
  browser. Text with no scheme opens as `https://` plus the text (`localhost:8080` is a
  host and port, not a scheme). Only `http` and `https` links open.
- Logins show as a three-column grid, one row per login: user name, password, and info.
  Each value is selectable text, so part of it can be selected and copied with ⌘C. A copy
  button at the end of each cell copies the whole value and confirms it. A record with no
  logins says so.
- Passwords are never masked. They show in a monospaced font so that l, 1, I, O, and 0
  look different.
- Text copied with a cell's copy button carries the `org.nspasteboard.ConcealedType`
  marker so clipboard-history tools skip it; a selection copied with ⌘C does not. There is no clipboard auto-clear.
- Notes are selectable text. Created and modified dates sit at the bottom in small type.

**Detail, edit mode**
- Edit (⌘E) turns the fields into editors in the same layout as view mode. The logins
  grid keeps its columns; each row gains a drag handle on the left and a remove (−)
  button on the right, and Add Login (+) sits below the grid. Dragging a row by its handle
  reorders the logins.
- Done requires an account name, and refuses to give a new or renamed record a name
  another record already uses, ignoring case, accents, and surrounding spaces. Several accounts at one site belong in
  one record as several logins.
- A new record starts with one empty login. Logins with all three fields empty are dropped on
  save. Removing a login takes effect in the draft; Cancel restores the record as it was.
- Done (⌘S or ⌘Return) saves, which updates `modified` and writes the file. Cancel
  (Escape) discards the changes.
- New Record (⌘N) creates a record and opens it in edit mode. If it is cancelled before
  its first save, it is not kept.
- Delete Record (⌘⌫) asks for confirmation, then writes a tombstone.
- The list allows several records to be selected with Shift-click and ⌘-click. With more
  than one selected, the detail pane shows the record clicked most recently, read-only,
  drawn as the top card of a small stack, under a banner with the count and Delete.
  Delete Record removes them all after one confirmation, and Edit is unavailable.
- While a record is being edited, the list, the search-field menu, and the commands that
  would leave the record (New Record, Delete Record, New and Open Database, Export, Change
  Master Password) are disabled, and the list is dimmed. The system's search field cannot
  be disabled and stays usable; the open edit stays on screen however the search changes.
  Done or Cancel ends the edit.
- Records can be copied between databases: drag them from one window's list to another
  (a plain drag copies; ⌘-drag moves, deleting the originals only after the target has
  saved them), or Copy (⌘C) in one list and Paste (⌘V) in another. The transfer stays
  inside the app and never uses the system clipboard; the app's record clipboard is
  cleared on every lock. A copied record gets a new `id` in the target and keeps its
  `created` date.
- Records whose account names collide (ignoring case, accents, and surrounding spaces)
  are shown with a light pink background in the list, as BibDesk shows duplicates. A
  paste or drop that creates duplicates says how many. Done still refuses to give a new
  or renamed record a name another record uses; duplicates only arrive by copying,
  moving, or syncing.
- Lock (⌘L) locks right away. An open edit becomes a pending edit (see Unlock and lock).
- Right-clicking a record in the list offers Edit, Delete, Open Website, and Copy Website
  URL. It has no Copy User Name or Copy Password: a record can have several logins, so
  credentials are copied from the detail view.

**Unlock screen**
- Shows the database file name, a password field, and a Touch ID button when enabled.
  A wrong password gives an inline error with no delay.

### iOS

The same core and views in a `NavigationStack`: the search list, then the record detail.
At compact width each login becomes a card with the user name, password, and info stacked, captioned
"Login 1 of 3" when there are several. In edit mode each card has a drag handle and a
remove button in its caption row, and an Add Login button follows the last card. On
iPad, at regular width, the app uses the Mac's two-pane layout.

Copy and paste is the only way to get credentials into other apps.

## Export

Export writes the live records to a plain JSON file, the escape hatch that keeps the data
readable without SpielPasswords. The file is UTF-8, pretty-printed with sorted keys:

```json
{
  "exported" : "2026-10-03T15:00:00Z",
  "format" : "SpielPasswords export",
  "records" : [
    {
      "accountName" : "Example Bank",
      "created" : "2019-04-02T10:00:00Z",
      "id" : "…",
      "logins" : [ { "info" : "…", "password" : "…", "userName" : "…" } ],
      "modified" : "2026-09-18T08:30:00Z",
      "notes" : "…",
      "websiteURL" : "https://bank.example.com"
    }
  ],
  "version" : 1
}
```

Records are in list order, dates are ISO 8601 in UTC, and tombstones are not exported.
The default file name is `SpielPasswords Export.json`. The app warns that the file is
unencrypted.

The product has no import. Import from other password managers is a later feature.

## Release plan

1. **Core:** record model, file format and encryption, merge, search, and export, all
   under test.
2. **Mac app:** unlock, list and search, detail view and edit, lock on sleep, Touch ID.
3. **Sync hardening:** external-change reload and conflict merge, tested with the file in
   iCloud Drive across two Macs.
4. **iOS app.**
5. **Distribution:** notarization and the choice between the Mac App Store and direct
   sale.

Items 1 to 3 are the macOS MVP, version 0.1. Version 1.0 is the first release with the iOS
app. The iOS app waits until the owner needs it and has the SpielSoft Apple Developer
account, which App Store installs on iOS devices need.

## Signing

The app is signed and distributed under the owner's SpielSoft Apple Developer account.
Until that account exists, development builds use the owner's personal team. The bundle
ID prefix, team, and file type identifier come from the gitignored `Config/Local.xcconfig`.
Touch ID needs a Keychain access group, which needs a signing team; builds without one
hide Touch ID and work with the master password alone. Moving to the SpielSoft team means
each account turns Touch ID on once more.
