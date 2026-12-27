# SpielPasswords Design

This is the decision document: what SpielPasswords is, how it stores data, and how the
interface behaves. Contribution rules are in `CONTRIBUTING.md`.

## Purpose

The app is a product from the start: it will be sold and distributed under
the SpielSoft developer account. It stays small on purpose. A record is a few text fields, the
owner makes up their own passwords, and copy and paste is enough on iOS. Features like password
generation, TOTP codes, browser AutoFill, and breach checks are out of scope until a
later release asks for them.

## Platform

SpielPasswords is a SwiftUI app for macOS 26+ on Apple silicon first, then iOS/iPadOS 26.5+ from
the same code. It is Apple-only, so it uses Apple's own frameworks: CryptoKit and CommonCrypto for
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
it lives with the system's Open and Save panels (the document picker on iOS), so it can
sit in iCloud Drive, a local folder, a folder shared by several accounts on one Mac, or
any synced folder. The app remembers each open file with a security-scoped bookmark and
reopens them at launch. One that cannot be reached at launch stays remembered and is tried
again at the next launch; the message saying so offers Forget, which removes it from the
list without touching the file. This needs no iCloud entitlement and works inside the App
Store sandbox.

Several databases can be open at once, one per window, for example a personal and a work
database. The rest of this section is the Mac; iOS is under Interface → iOS. Each window has its own lock state, search, selection, and edit. The app is not
document-based: owning the file lifecycle directly keeps locking and merging under its
control, which `NSDocument` would not. New Database, Open Database, Open Recent, and a
Finder double-click each open the database in its own window, locked; a database that is
already open just comes to the front. Closing a window closes its database; only changes
that could not be written ask first (see Unlock and lock). The Window menu lists the open
databases.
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

- The first unlock on a device uses the master password. The app then offers device
  unlock: Touch ID on the Mac; Face ID, Touch ID, or the device passcode on iOS, as Apple
  Wallet does. Accepting stores the data key in the Keychain under the database UUID. On
  the Mac the item is protected by the current biometric set, so enrolling a new
  fingerprint invalidates it and the master password is needed once more. On iOS it is
  protected by the device's biometrics or passcode, so a device without Face ID or Touch ID
  unlocks with its passcode. The offer asks about the next unlock, since this one is
  done: “Use Touch ID to unlock “Work” next time?” (“Face ID” on a device with it,
  “Unlock “Work” with your passcode next time?” without biometry), with Turn On and Not
  Now.
- On the Mac, the Touch ID request appears inside the database's unlock window using
  Apple's embedded authentication control, rather than a separate system authentication
  dialog. The window names the database and offers Use Master Password to cancel the
  fingerprint request and reveal the password field and Unlock button. Those password
  controls are hidden while Touch ID is active. Ordinary app commands, including Quit, remain usable. Authentication
  starts only after the embedded control is attached to that window; losing the key window,
  switching apps, closing, locking or quitting cancels the pending request. The same
  fingerprint-bound Keychain protection applies; a read that needs another prompt fails
  instead of opening a modal dialog. iOS keeps its system device-authentication interface.
- On iOS the unlock screen asks for device unlock by itself, at most once per lock: when a
  database is first opened after launch, and on coming back after a lock. The master
  password form is not drawn first; it shows only if the request is cancelled or fails.
  Behind the system's prompt there is only the database's name, not the app-switcher cover.
  Records appear once the prompt has gone.
- One device unlock opens every open database that is locked and has it on, so after
  launch, Lock, or sleep a single touch (or passcode) unlocks all the windows. A database
  opened later asks on its own.
- The app locks when the Mac sleeps, when the screen locks, and when the app quits. On iOS
  it locks when the device locks, when the app is closed, and when the app comes back after
  more than 5 minutes away; a shorter switch to another app does not lock it, so a password
  can be pasted elsewhere and the app picked up again. iOS tells a backgrounded app about a
  device lock only while it is still running, so the app keeps running for a short while
  after it is left to notice a device lock that follows soon after, and the 5-minute rule
  covers a lock it did not see. While the
  iOS app is in the app switcher, its preview shows no records. There is no idle timer.
  Lock, and every automatic lock, locks all open databases at once.
- Locking drops the decrypted records and the data key from memory and shows the unlock
  screen. Unlocking again returns to the record that was selected.
- Changes are saved as they are made (see Interface → Detail, edit mode), so a lock, a
  quit, or closing a window first ends an open edit: the field being typed in is saved, as
  when it loses focus, and edit mode ends. An account name that is blank or taken goes
  back to its last saved value, and a new record that never had an acceptable name is not
  kept. A database always unlocks to its records, never in edit mode, and nothing about an
  edit is kept across a lock or a quit.
- Changes that could not be written to the file (see Sync and conflicts) are the only
  thing that asks: Lock, closing the window, and quitting (logging out and shutting down
  too) ask whether to Save As… or Discard Changes, and Cancel stops the lock, close, or
  quit. A lock that cannot ask (sleep, screen lock, device lock, or the app being ended)
  discards them, and after the next unlock a notice says how many records lost changes.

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
  being edited shows in the edit pane at once, except in the field being typed in, and
  the pane notes it; the edit's undo history is cleared, so Undo and Cancel never reach
  back past a change made elsewhere. If the record is deleted elsewhere, the edit ends and
  a notice says so.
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
- Each change is saved as soon as it is made (see Interface → Detail, edit mode), so no
  unsaved state lasts long enough to conflict.
- On iOS, the file presenter and the poll run only while the app is in front: iOS requires
  presenters to be removed from a suspended app. They stop when the app goes to the
  background and start again when it returns, after the 5-minute lock check, and the app then
  reads the file once, as the Mac does when its app becomes active, so a change made
  elsewhere while the app was away is merged on return.
- A file iCloud has not downloaded (a placeholder, on iOS or on a Mac that optimizes
  storage) is never taken for a missing or deleted file. The app starts the download, the
  unlock screen says "Downloading from iCloud…" and offers no unlock until the file is here,
  and a database opened or restored in that state is listed at once and checked when the
  download ends. Nothing on the main thread waits for a download: a save refused for that
  reason is a failed write, below.
- A failed write keeps the change in the open database, and an alert says why (the file
  was moved or deleted, the disk is full, no permission, not downloaded yet) and offers
  Save As…. Save As writes the open database, with the same master password, to a new
  file chosen in the Save panel (the document picker on iOS); that file becomes the open
  database, and the old file is left as it is, so other devices must open the new one,
  which the alert says. Declined, a notice in the window says the changes are not saved
  and offers Save As… again. Every later change tries the file again, and the notice goes
  once a write succeeds. A write refused with a permission error also turns the database
  read-only.

## Interface

Interactive prototypes illustrate these screens; this document defines their behavior.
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
- Changes are saved as they are made, as in Calendar. A text field is saved when it loses
  focus: Return (in every field but the notes), Tab, a click elsewhere, Done, a lock, or
  closing the window. Adding, removing, or reordering a login is saved at once. Each save
  updates `modified` and writes the file. Escape puts back the saved value of the field
  being typed in. Logins with all three fields empty are not written; they stay on screen
  until the edit ends.
- Undo (⌘Z) and Redo (⇧⌘Z) step through the changes saved since Edit, each step saved
  like any change; while a field is being typed in, they act on its text, as in any text
  field. The history belongs to the edit: once it ends there is nothing to undo.
- Done (⌘S or ⌘Return) saves the field being typed in and ends the edit. Cancel (⌘.)
  puts the record back as it was at Edit, saving it again, and ends the edit; for a new
  record, Cancel deletes it.
- An account name is required, and a new or renamed record cannot take a name another
  record already uses, ignoring case, accents, and surrounding spaces; a record that
  already shares its name (from copying or syncing) can still be edited. A name that is
  blank or taken is not saved: the field says why, and every other field is disabled
  until the name is acceptable or Escape puts back the saved one. Several accounts at one
  site belong in one record as several logins.
- New Record (⌘N) opens a record with a blank account name and one empty login in edit
  mode, the name focused and every other field disabled. It is written when its name is
  saved; until then nothing is kept, and Cancel or a lock leaves nothing behind.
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
  paste or drop that creates duplicates says how many. Editing never gives a new or
  renamed record a name another record uses; duplicates only arrive by copying, moving,
  or syncing.
- Lock (⌘L) locks right away, ending an open edit (see Unlock and lock).
- Right-clicking a record in the list offers Edit, Delete, Open Website, and Copy Website
  URL. It has no Copy User Name or Copy Password: a record can have several logins, so
  credentials are copied from the detail view.

**Unlock screen**
- Shows the database file name, a password field, and a Touch ID button when enabled.
  A wrong password gives an inline error with no delay.

### iOS

The same core, and as much of the Mac app's code as fits, in iPhone and iPad layouts that
follow Apple's own apps.

**Databases.** The first screen lists the remembered databases, as Notes lists its folders,
with New Database and Open Database. Open uses the system document picker, so a database
can live wherever the user keeps it: iCloud Drive, another sync provider, or on the
device. A database opened from the Files app joins the list. Tapping a database opens it
locked; unlocking shows its records, and Back returns to the list. A database stays
unlocked when Back leaves it, until the device locks, and the list shows which databases
are unlocked. A remembered database that cannot be reached is listed as unavailable.
Removing a database from the list closes it and forgets it, but never deletes the file. The app supports several windows, one database each; on
iPad, whether they sit side by side follows the system's multitasking setting (full-screen
apps, windowed apps, or Stage Manager). A restored database window reconnects to the
session already reopened for its remembered file; if that database was forgotten or is
not open, it offers Show Databases instead of opening a file from scene state. One
data-driven window group serves both forms: an ordinary launch has no database value,
and Open in New Window supplies one. List windows receive Files URLs; standalone
windows defer those events to a list window.

**Records.** The databases, the selected database's records, and the selected record are
one three-column split view, as in Notes: a stack at compact width (databases, records,
record) and columns at regular width. A window opened for one database shows its records
and record, as on the Mac. Search is the system search field; as on the Mac, a filter menu
in the bar picks the field searched. The record count shows with the list, and duplicate
names are shaded pink.

**Detail.** At compact width, accessibility text sizes, or an iOS detail pane narrower than 640 points,
each login is a card with the user name, password, and info
stacked, captioned "Login 1 of 3" when there are several; all three always show, an empty
one as an empty line with no copy button, and so do the notes. Wider regular-width panes use the Mac's grid at other text sizes. Copy controls have at least 44 × 44 point touch
targets in both layouts. Values are selectable, and each has a copy button that copies the
whole value. Copies stay on this device: they are not offered to other devices through
Universal Clipboard. Copy and paste is the only way to get credentials into other apps.

**Edit.** Edit in the navigation bar turns the record into a form at every width: fields for
the account name and website URL, a Logins section whose rows are the login cards, and the
notes. Cancel and Done are in the bar, and the title is the account name, or New Record.
Cancel is always enabled. Each login shows the system's delete control and reorder handle,
as in Contacts; Add Login follows the last card. A field is saved when the keyboard moves
to another field or is dismissed, and Undo is the system's (shake, or three fingers). The
editing rules are the Mac's.

**Keyboard and accessibility.** An external keyboard offers ⌘N for New Record, ⌘E for
Edit, ⌘Return for Done, Escape for Cancel, ⌘⇧N for New Database, and ⌘O for Open Database.
Commands target the active scene and use the same availability guards as visible controls;
modal flows suppress database commands. Native text copy, paste and undo retain their
normal behavior. New Database and Change Master Password use Next to advance through
password fields, Go to submit, and focus the field that fails validation. A wrong current
password is reported under its own field, which takes the focus back. An error goes away as
soon as a password is edited. On the unlock screen the keyboard waits for a tap on the
password field, a tap outside the field puts it away, and it stays for another try after a
wrong password. The unlock form sits under the database's title, so it does not move with
the keyboard and on an iPhone Unlock with Face ID or Passcode stays above it; an iPad window
of one database has no title and centers the form under its name. The form scrolls when the
keyboard or a short window leaves insufficient height. About wraps within the available
width. Essential actions remain available through visible controls.

**Delete.** A record is deleted from the Delete Record button at the end of the compact
detail, or from a swipe or the context menu on its row in the list. Each asks first, and
deleting from the detail returns to the list.

**Elsewhere.** The records column's More menu, beside the filter menu, holds Export…,
Change Master Password…, Paste Records, the device-unlock switch, and About SpielPasswords.
Export… and Change Master Password… are off whenever the Mac's menu items are. Export shows
the Mac's warning and then the system's file exporter, which offers `SpielPasswords
Export.json`. The file's privacy is the user's choice of where to save it: a file provider
may not report owner-only permissions, so the app neither checks nor removes the file, and
the warning says to keep it safe. The result is not announced unless it failed; the
exporter closing is the confirmation. About is a sheet with a Done button, showing the app
icon clipped to the system's corner shape. On both platforms, “A SpielSoft product” sits
above the app icon, followed by the app name and version; the copyright, source link and privacy-policy link
remain at the bottom, without a separate SpielSoft wordmark. The databases column has a More menu with About
too, so it can be reached before anything is unlocked. Records copy between databases with
Copy and Paste Records in a row's menu (Paste Records is also in the More menu), and on iPad
by dragging between windows; a drop always copies, since there is no key to hold.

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
app.

## Signing

The app is signed and distributed under the owner's SpielSoft Apple Developer account.
Until that account exists, development builds use the owner's personal team. The bundle
ID prefix, team, and file type identifier come from the gitignored `Config/Local.xcconfig`.
Device unlock needs a Keychain access group, which needs a signing team; builds without one
hide it and work with the master password alone. iOS builds for a device use the same
team. Moving to the SpielSoft team means each account and device turns device unlock on
once more.
