# SpielPasswords Implementation Slices

This is the work plan. `DESIGN.md` says what to build and `AGENTS.md` says how work is
done; this file cuts the work into bounded slices. Each slice is done by one Sonnet agent,
briefed and then reviewed by the director (the Opus session). Ian owns the project and
settles anything the two cannot agree on.

The plan is deliberately incomplete. Slices get vaguer further down, and each phase
ends with a checkpoint slice where work stops until Ian has looked at the result.

## Checklist

Tick a slice here when the director has reviewed it, and add the commit hash once Ian has
committed it. This list is the only place status is kept. A `👤` marks a step Ian does;
a `⏸` marks a checkpoint where work stops until Ian has looked.

**Phase C: core package**
- [x] C0. Package skeleton — `a0c5c4b`
- [x] C1. Record model and payload encoding — `a0c5c4b`
- [x] C2. Editing rules — `a0c5c4b`
- [x] C3. Key derivation and key wrapping — `a0c5c4b`
- [x] C4. File header encoding — `a0c5c4b`
- [x] C5. Create and open a database file — `a0c5c4b`
- [x] C6. Master password change and data-key unlock — `a0c5c4b`
- [x] C7. Format fixture — `a0c5c4b`
- [x] C8. Merge — `a0c5c4b`
- [x] C9. Search, sorting, and URL rules — `a0c5c4b`
- [x] C10. CSV export — `a0c5c4b`
- [x] C11. Vault — `a0c5c4b`
- [x] C13. JSON export replaces CSV export
- [x] C14. Calibrate iterations with `CCCalibratePBKDF`
- [x] ⏸ C12. Review the core with Ian; decisions D1–D12 confirmed and moved into `DESIGN.md`

**Phase M: Mac app**
- [ ] 👤 M1. Create the Xcode project
- [ ] M2. Database file lifecycle
- [ ] M3. Unlock and lock
- [ ] M4. List and search
- [ ] M5. Detail view mode
- [ ] M6. Edit mode
- [ ] M7. Export and change password
- [ ] ⏸ M8. Ian uses the app; Touch ID planned

**Later (sliced after M8)**
- [ ] T. older-app migration (T1–T4)
- [ ] ⏸ R1. Re-evaluate with Ian after daily use
- [ ] S. Sync hardening, I. iOS app, D. Distribution

## How a slice runs

1. **Brief.** The director gives the agent one slice from this file, plus anything learned
   since the slice was written.
2. **Read.** The agent reads `AGENTS.md`, the `DESIGN.md` sections the slice names, and the
   code the slice touches. Nothing else is needed.
3. **Agree on the method.** Each slice proposes a method. If the agent thinks the method is
   wrong or a better one exists, it stops before writing code and reports
   `DISAGREE: <what and why>`. The director answers. If the two still disagree after one
   exchange, that is a stop condition: the director takes both positions to Ian.
4. **Build test-first.** Write one behavior test through the public interface, run it and
   see it fail, then make it pass. Repeat for the next behavior.
5. **Stay in scope.** Do not touch files outside the slice, and do not decide things that
   `DESIGN.md` and the slice leave open. When something unexpected comes up, stop and
   report `QUESTION: <what>`.
6. **Report.** End with: what changed (files), the test names added, the final `swift test`
   (or `xcodebuild`) result, and anything the director should look at. Do not commit.
7. **Review.** The director reads the diff and the test output and checks it against the
   review list below. Fixes go back to the same agent. Then the slice is ticked in the checklist at the top,
   and Ian decides whether to commit.

### Review list

- Data rules live in `SpielPasswordsCore`; the app target only displays, calls the core,
  and does file and Keychain access.
- Every behavior has a test, and the test was seen failing first.
- Encryption and merge: every path in the slice has a test, including the failing ones.
- Fixtures use obviously fake values. No `.spielpasswords`, `.csv`, or export file is added.
- No change outside the slice's files. No new third-party dependencies.
- Public names match the ones used by earlier slices.

## Decisions made for this plan

`DESIGN.md` leaves these details open. The slices use the choices below. Ian can overrule
any of them; once confirmed at checkpoint A they move into `DESIGN.md`.

| # | Question | Choice in this plan |
|---|---|---|
| D1 | Test framework | Swift Testing (`import Testing`), run with `swift test`. |
| D2 | How the data key is wrapped | AES Key Wrap (RFC 3394, CryptoKit `AES.KeyWrap`). Unwrapping fails cleanly on a wrong key, which is how a wrong password is detected. |
| D3 | Is the header protected | Yes. The header bytes are the GCM additional authenticated data, so editing any header byte makes the file fail to open. |
| D4 | Master password text | Normalized to Unicode NFC before key derivation, so the same password typed on a Mac and an iPhone gives the same key. |
| D5 | PBKDF2 iteration floor | New databases use at least 600,000 iterations, or more if calibration to 0.5 s says so. Calibration uses CommonCrypto's `CCCalibratePBKDF` (Apple's API; slice C14). Opening accepts 1 to 50,000,000; anything else is treated as corrupt. Tests use low counts for speed. |
| D6 | Merge tie: same `modified` on both sides | The copy whose encoded JSON sorts first wins, so the merge is the same in either direction. |
| D7 | Merge: tombstone and record at the same instant | The tombstone wins. |
| D8 | Merge: record modified after the tombstone's `deletedAt` | The record survives and the tombstone is dropped from the result. |
| D9 | Merge: two tombstones for one `id` | Keep the later `deletedAt`. |
| D10 | Website URL with no scheme | Open it as `https://` plus the text. Only `http` and `https` URLs open. |
| D11 | Export format | JSON, as specified in `DESIGN.md` → Export (slice C13). CSV export is dropped. |
| D12 | Creating the Xcode project | Ian creates it in Xcode's New Project window (slice M1), because that is where the signing team and bundle ID are chosen. Hand-written project files break too easily. |

Status (2026-10-03): Ian confirmed D4, D10, and D12, and asked that D1–D3 follow Apple's
stated best practice, which they do. D10 was refined in C9: text like `localhost:8080`
is a host and port, not a scheme. Ian then agreed D6–D9, asked that D5 follow Apple's
advice (calibration moves to `CCCalibratePBKDF`), and replaced CSV export with JSON (D11).
All twelve are now written into `DESIGN.md`, `AGENTS.md` (D1), and this file (D12).

## Public interface sketch

The core slices build toward this interface. Names can change only by agreement with the
director, because later slices are written against them.

```swift
public struct Login: Codable, Hashable, Sendable { var userName: String; var password: String }
public struct Record: Codable, Hashable, Identifiable, Sendable {
    let id: UUID; var accountName: String; var websiteURL: String
    var logins: [Login]; var notes: String; var created: Date; var modified: Date
}
public struct Tombstone: Codable, Hashable, Sendable { let id: UUID; let deletedAt: Date }
public struct Database: Codable, Equatable, Sendable { var records: [Record]; var tombstones: [Tombstone] }

public enum DatabaseFileError: Error, Equatable {
    case notADatabase, unsupportedVersion(UInt16), unsupportedKDF(UInt8),
         corrupted, wrongPassword, dataKeyRejected
}

public enum SearchScope: CaseIterable, Sendable { case allFields, accountName, websiteURL, userName, password, notes }

public final class Vault   // the open database: header, data key, and records (slice C11)
```

Every function that stamps a time takes `now: Date` as a parameter so tests control the
clock.

---

## Phase C: the core package

All of phase C lives in `SpielPasswordsCore/` at the repository root and is verified
with `swift test` run in that folder.

### C0. Package skeleton

- **What:** Create the `SpielPasswordsCore` Swift package with a library target, a test
  target, and one passing placeholder test.
- **Why:** Every later slice needs a package to add to and a test command that works.
- **Method:** `Package.swift` with `swift-tools-version: 6.2` or later, Swift 6 language
  mode, platforms `.macOS(.v26)` and `.iOS(.v26)`. Library product `SpielPasswordsCore`.
  Test target `SpielPasswordsCoreTests` using Swift Testing. Confirm `.gitignore` already
  covers `.build/` and `.swiftpm/`.
- **Done when:** `swift test` in `SpielPasswordsCore/` builds and passes one test with no
  warnings.
- **Out of scope:** Any model code.

### C1. Record model and payload encoding

- **What:** `Login`, `Record`, `Tombstone`, and `Database` as in the sketch, and
  `Database.encodedPayload() -> Data` / `Database(payload: Data)` for the JSON payload.
- **Why:** Everything else (encryption, merge, search, export) works on these types. The
  payload encoding has to be exact, because merge compares `modified` dates that have
  just been through a save and a load.
- **Read:** `DESIGN.md` → Records.
- **Method:** Plain structs with synthesized `Codable`. One shared `JSONEncoder`
  configured with `.sortedKeys` and the default date strategy (a `Double`, which
  round-trips exactly), and a matching decoder. Bad JSON throws
  `DatabaseFileError.corrupted`.
- **Tests:** Round trip keeps every field. Login order is kept, including three or more
  logins. Empty logins list round-trips. Dates with sub-second parts come back exactly
  equal. Garbage data throws `.corrupted`.
- **Done when:** The tests above pass.
- **Out of scope:** Editing rules (C2) and encryption.

### C2. Editing rules

- **What:** Pure functions on `Database` for the edits the interface makes:
  `Record.newDraft(now:)`, `Database.save(_ record:, now:)`, and
  `Database.delete(id:, now:)`.
- **Why:** `DESIGN.md` sets rules for edits (empty logins dropped, `modified` updated, a
  new record starts with one empty login, deletes leave tombstones). AGENTS.md puts rules
  in the core, not in views.
- **Read:** `DESIGN.md` → Records, and Interface → Detail, edit mode.
- **Method:** `newDraft` returns a record with a fresh `id`, one empty `Login`, and
  `created == modified == now`; it is not inserted. `save` drops logins whose user name and
  password are both empty, sets `modified = now`, and inserts or replaces by `id`, keeping
  the stored `created` when replacing. `delete` removes the record and appends
  `Tombstone(id:, deletedAt: now)`. Deleting an unknown id does nothing.
- **Tests:** One for each rule above. A login with only one field filled is kept. Saving
  twice keeps one record. Saving a record whose id has a tombstone is still allowed (the
  interface cannot do it, but the core should not crash).
- **Done when:** Tests pass.
- **Out of scope:** Merge.

### C3. Key derivation and key wrapping

- **What:** An internal `KeyDerivation` type for PBKDF2-HMAC-SHA256, iteration
  calibration, and data-key wrap/unwrap.
- **Why:** This turns the master password into the key that guards the data key. Mistakes
  here either lock Ian out or weaken the file.
- **Read:** `DESIGN.md` → Encryption. Decisions D2, D4, D5.
- **Method:** `CCKeyDerivationPBKDF` from CommonCrypto with `kCCPRFHmacAlgSHA256`, 32-byte
  output, 16-byte random salt. NFC-normalize the password
  (`precomposedStringWithCanonicalMapping`) and use its UTF-8 bytes.
  `calibratedIterations(target: 0.5)` times a sample run and scales up, never returning
  less than 600,000. Wrap with `AES.KeyWrap.wrap`; unwrap failure throws `.wrongPassword`.
- **Tests:** A known-answer test against a published PBKDF2-HMAC-SHA256 test vector.
  Same password and salt give the same key; different salt gives a different key. NFC
  and NFD spellings of "café" give the same key. Wrap then unwrap returns the data key;
  unwrapping with a key from a different password throws `.wrongPassword`. Calibration
  never returns less than 600,000 (do not assert timing).
- **Done when:** Tests pass and run in well under a second (use low iteration counts in
  tests).
- **Out of scope:** File layout.

### C4. File header encoding

- **What:** An internal `FileHeader` struct and its exact byte layout, with parsing that
  rejects bad input.
- **Why:** The header is the only plaintext part of the file. A strict parser is what
  turns damaged or foreign files into clear errors instead of crashes.
- **Read:** `DESIGN.md` → Encryption. Decision D5.
- **Method:** Big-endian layout:
  `"SPWD"` (4 bytes) · format version `UInt16` = 1 · database UUID (16 bytes) ·
  KDF id `UInt8` (1 = PBKDF2-HMAC-SHA256) · iterations `UInt32` · salt length `UInt8` +
  salt · wrapped-key length `UInt8` + wrapped key. Everything after the header is the
  payload. `FileHeader.parse(_ data:) throws -> (FileHeader, payloadOffset: Int)`. Check
  the magic first (`.notADatabase`), then the version (`.unsupportedVersion`), then the KDF
  (`.unsupportedKDF`); any truncation or out-of-range value is `.corrupted`.
- **Tests:** Round trip. Empty data and wrong magic → `.notADatabase`. Version 2 →
  `.unsupportedVersion(2)`. KDF id 9 → `.unsupportedKDF(9)`. Truncated at every byte
  position → `.corrupted` or `.notADatabase`, never a crash. Iterations 0 →
  `.corrupted`.
- **Done when:** Tests pass.
- **Out of scope:** Encrypting the payload.

### C5. Create and open a database file

- **What:** `DatabaseFile` with `create(database:password:iterations:databaseID:)`
  returning file `Data` and the data key, `open(_ data:, password:)` returning the
  `Database`, header, and data key, and `seal(_ database:, header:, dataKey:)` for later
  saves.
- **Why:** This is the round trip every save and unlock goes through. A bug here loses
  data.
- **Read:** `DESIGN.md` → Encryption. Decisions D2, D3.
- **Method:** Random 256-bit data key (`SymmetricKey(size: .bits256)`). Payload is
  `AES.GCM.seal(payload, using: dataKey, authenticating: headerBytes).combined`. Each
  `seal` uses a fresh nonce. Open: parse header → derive key → unwrap (`.wrongPassword`)
  → GCM open (`.corrupted`) → decode payload (`.corrupted`).
- **Tests:** Create then open returns the same database. Wrong password →
  `.wrongPassword`. Flip one byte in the payload → `.corrupted`. Flip one byte in the
  salt, iteration count, or database UUID → fails (`.wrongPassword` or `.corrupted`, never
  wrong data). Truncate the payload → `.corrupted`. Two seals of the same database give
  different bytes that both open. An empty database round-trips.
- **Done when:** Tests pass.
- **Out of scope:** Password change and data-key unlock (C6).

### C6. Master password change and data-key unlock

- **What:** `DatabaseFile.changePassword(_ data:, old:, new:, iterations:)` and
  `DatabaseFile.open(_ data:, dataKey:)`.
- **Why:** Password change has to keep every record and leave the old password useless.
  Opening by data key is what Touch ID will use later.
- **Read:** `DESIGN.md` → Encryption, Unlock and lock.
- **Method:** Change password: open with the old password, make a new salt, derive the new
  key, rewrap the same data key, build the new header, and seal the payload again (the
  header is authenticated, so the payload must be re-sealed). The database UUID and data
  key stay the same. Open by data key: parse header, GCM open; failure is
  `.dataKeyRejected`.
- **Tests:** After a change, the new password opens and the old one gives
  `.wrongPassword`. Records are identical before and after. Database UUID unchanged. The
  data key from before the change still opens the new file. Changing with a wrong old
  password → `.wrongPassword` and no output. A random data key → `.dataKeyRejected`.
- **Done when:** Tests pass.

### C7. Format fixture

- **What:** A small checked-in file in format version 1, plus a test that opens it.
- **Why:** If a later change breaks reading existing files, this test fails instead of
  Ian's database.
- **Method:** Generate the file once with a test helper, from two fake records ("Example
  Bank", user `alice@example.com`, password `correct-horse-1`), 1,000 iterations,
  master password `fixture-password`. Save it as
  `Tests/SpielPasswordsCoreTests/Fixtures/format-v1.fixture` (not `.spielpasswords`,
  which `.gitignore` blocks) and load it as a test resource. Leave the generator in the
  tests, but disabled.
- **Tests:** The fixture opens and every field matches the expected values.
- **Done when:** Test passes; the fixture is under 2 KB.

### C8. Merge

- **What:** `Database.merged(with other: Database) -> Database`.
- **Why:** This is how two copies of the file from iCloud become one. A merge bug either
  loses edits or brings deleted records back.
- **Read:** `DESIGN.md` → Sync and conflicts. Decisions D6–D9.
- **Method:** Group records and tombstones by `id`. For each id: pick the newest record
  (ties by D6) and the latest tombstone (D9); if both exist, the tombstone wins when
  `deletedAt >= modified` (D7), otherwise the record wins and the tombstone is dropped
  (D8). Return records and tombstones sorted by `id.uuidString` so the result is
  deterministic.
- **Tests:** Disjoint records are unioned. Newer `modified` wins from either side. Equal
  `modified` gives the same result both ways. A tombstone removes an older record from
  either side. A record edited after the delete survives and the tombstone goes. Equal
  timestamps: the tombstone wins. Two tombstones keep the later one. Properties over a
  few hand-built databases: `a.merged(with: b) == b.merged(with: a)`,
  `a.merged(with: a) == a` (after sorting), and merging is associative.
- **Done when:** Tests pass.

### C9. Search, sorting, and URL rules

- **What:** `Database.search(_ query:, scope:) -> [Record]`, list sorting and section
  letters, the host shown under each row, and the URL to open.
- **Why:** The list, its sections, and search are the most-used part of the app, and
  `DESIGN.md` gives exact rules for them.
- **Read:** `DESIGN.md` → Interface → List, Search, Detail view mode. Decision D10.
- **Method:** Match with
  `range(of: query, options: [.caseInsensitive, .diacriticInsensitive])`. An empty query
  returns every record. User name and password scopes match any login. Sort by
  `accountName` with the same options. `Record.sectionLetter` is the folded uppercase
  first letter, or `#` for a digit, symbol, or empty name. `Record.displayHost` is the URL
  host without a leading `www.`, or the raw text when it does not parse.
  `Record.openableURL` adds `https://` when there is no scheme, and is nil unless the
  scheme is `http` or `https`.
- **Tests:** Case and accent folding ("ÉCOLE" finds "ecole"). Each scope finds only its
  own field. The second login's password is found. Sorting puts "apple" before "Brave"
  and "Émile" with the E's. Section letters for "1Password", "", and "Éclair". Hosts for
  `https://www.brave.com/x`, `brave.com`, and `not a url`. Openable URLs for those three
  and for `javascript:alert(1)` (nil).
- **Done when:** Tests pass.

### C10. CSV export

- **What:** `Database.csvExport() -> Data`.
- **Why:** Export is the escape hatch that keeps the data readable without the app.
- **Read:** `DESIGN.md` → Export. Decision D11.
- **Method:** Header row `Account Name,Website URL,User Name,Password,Notes`. One row per
  record, in sort order (C9). User names and passwords joined with `\n` in login order.
  Quote a field when it contains a comma, quote, CR, or LF; double any quotes inside.
- **Tests:** Header row. A record with three logins has three lines in each of the user
  name and password columns. Commas, quotes, and newlines in notes survive a hand-written
  parse. Tombstones are not exported. A record with no logins has empty columns.
- **Done when:** Tests pass.

### C11. Vault

- **What:** `Vault`, the object the app holds while a database is unlocked. It wraps the
  header, data key, and `Database`, and exposes the operations from C2, C6, C8, C9, and
  C10 plus `fileData()` for writing.
- **Why:** The app should hold one object and call methods on it, with no crypto or
  rule-making of its own.
- **Method:** `Vault.create(password:, now:)` (calibrated iterations, new database UUID),
  `Vault.unlock(_ data:, password:)`, `Vault.unlock(_ data:, dataKey:)`, `save`, `delete`,
  `changePassword`, `merge(remoteFileData:)` (opens the other copy with this vault's data
  key; a different database UUID throws), `fileData()`, and read-only `records`,
  `databaseID`, `dataKey`. Main-actor isolated or `Sendable` is the agent's call; explain
  the choice in the report.
- **Tests:** A full life cycle: create, save two records, delete one, write, unlock from
  the bytes, and see one record and one tombstone. Merge with a copy edited elsewhere.
  Merge with another database's file throws.
- **Done when:** Tests pass, and the whole core suite runs in under five seconds.

### C13. JSON export replaces CSV export

- **What:** `Database.jsonExport(now:) -> Data` and `Vault.jsonExport(now:)`, replacing
  `csvExport()` on both, whose code and tests are removed.
- **Why:** Ian chose JSON as the only export format (D11): it is standard, keeps a
  record's logins as a list, and needs no quoting rules.
- **Read:** `DESIGN.md` → Export, which gives the exact shape.
- **Method:** A private `Codable` export struct (`format`, `version`, `exported`,
  `records`) with a per-record struct, so the export format is independent of the internal
  payload. `JSONEncoder` with `[.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]` and
  `.iso8601` dates. Records from `sortedRecords`; tombstones excluded.
- **Tests:** Decoding the output gives back every field of every live record, in list
  order, with logins in order. Tombstones absent. Top-level `format`, `version` 1, and
  `exported` equal to `now`. Slashes in URLs are not escaped. Accented text survives.
  Exact output for a one-record database pins the layout. No file I/O.
- **Done when:** Tests pass; no `csv` remains in `Sources/`.

### C14. Calibrate iterations with CCCalibratePBKDF

- **What:** `KeyDerivation.calibratedIterations(target:)` uses CommonCrypto's
  `CCCalibratePBKDF` instead of its own timing loop.
- **Why:** Ian asked that the iteration count follow Apple's advice (D5), and
  `CCCalibratePBKDF` is Apple's API for exactly this.
- **Method:** Call `CCCalibratePBKDF(kCCPBKDF2, passwordLength, 16, kCCPRFHmacAlgSHA256,
  32, milliseconds)` with a typical password length, then clamp to
  600,000...50,000,000 as now. A zero return falls back to the floor.
- **Tests:** The existing floor test still passes; add one that the result never exceeds
  the maximum. Do not assert timing.
- **Done when:** Tests pass and the old timing code is gone.

### C12. Stop here: review the core with Ian — checkpoint

The director summarizes the core for Ian: the public interface, test count, the
decisions table above, and anything that came up during the slices. Ian confirms or
changes D1–D12; the confirmed ones are written into `DESIGN.md`. Ian also supplies what M1
needs: the SpielSoft team and bundle ID prefix, or a go-ahead to build unsigned for now.

---

## Phase M: the Mac app

No test launches the app (AGENTS.md), so each slice is verified by `xcodebuild build`
passing with no warnings, plus a short manual check for Ian. Any rule that turns up while
building a view moves into the core with a test.

These slices are less detailed than phase C. The director refines each one before
handing it out.

### M1. Create the Xcode project — Ian

Ian, in Xcode: New Project → macOS App, SwiftUI, Swift Testing, name `SpielPasswords`,
saved at the repository root. Pick the SpielSoft team if it is ready, otherwise
"Sign to Run Locally". Then add `SpielPasswordsCore` as a local package and link it to the
app target. Turn on App Sandbox with User Selected File: Read/Write. The director then
checks that `xcodebuild build` works from the command line.

### M2. Database file lifecycle

New Database (save panel, password entered twice, a plain warning that a forgotten
password loses the data), Open Database (open panel), a remembered security-scoped
bookmark that reopens at launch, and Show Database in Finder. Reads and writes go
through `NSFileCoordinator` with atomic writes. A single `Window` scene, not a
document-based app. The app model is an `@Observable` with three states: no database,
locked, unlocked.
**Ian checks:** creates a database in a test folder, quits, relaunches, and the same file
reopens.

### M3. Unlock and lock

Unlock screen (file name, password field, inline error on a wrong password). Lock on ⌘L,
on sleep, on screen lock, and on quit. Locking drops the `Vault`. Check against the
`MacLocked` prototype.
**Ian checks:** wrong password shows the error; sleep and ⌘L both return to the unlock
screen.

### M4. List and search

Two-pane `NavigationSplitView`. List with section headers, host subtitles, and a record
count. Search field with the scope menu; ⌘F focuses it and Escape clears it. Sorting,
sections, and matching all come from C9.

### M5. Detail view mode

Title, link, logins grid with click-to-copy and a confirming copy icon, monospaced and
unmasked passwords, notes, and dates. Copies go to the pasteboard with the
`org.nspasteboard.ConcealedType` marker. A record with no logins says so. Check the
layout against the `Main` prototype.

### M6. Edit mode

Edit, Done, and Cancel with their shortcuts; draggable login rows, Add Login, remove;
New Record and Delete Record with confirmation. Saving goes through `Vault.save`, then the
file is written. An open edit is saved before locking. Check against the `MacEdit`
prototype. This slice may need splitting in two (editing; new and delete); the director
decides before handing it out.

### M7. Export and change password

Export as JSON (unencrypted warning, save panel, default name `SpielPasswords Export.json`) and Change Master Password, both in the
File menu.

### M8. Stop here: Ian uses the app — checkpoint

Ian tries the app on a test database with made-up records. The director collects the
problems found into new slices. This is also where Touch ID gets planned, depending on
the SpielSoft signing setup.

---

## Later phases (to be planned after M8)

### T. older-app migration

Moving Ian's older-app data is a one-off for Ian, not a product feature, so it is not in
`DESIGN.md`. The app ships no importer. The plan:

- Ian exports the older-app Passwords form to CSV, outside this repository.
- A throwaway command-line tool in `Tools/CSVImportExample` (its own package, depending on
  `SpielPasswordsCore` by path) reads the CSV and writes a new `.spielpasswords` file
  through the core. It asks for the new master password at run time. It matches columns
  by header name and keeps older-app creation and modification dates when present.
- It splits the User Name and Password fields on newlines and pairs them by line into
  logins. When the line counts differ, the extra lines become logins with one side empty,
  and the tool lists those records by account name so Ian can tidy them in the app.
- It prints counts and account names only, never user names, passwords, or notes. It is
  never part of the app target or shipped.
- Ian checks the count in the app (about 280) and spot-checks records with several
  logins, then deletes the CSV. The tool is removed from the repository once Ian confirms
  the migration.

Rough slices: T1 builds the tool with a CSV reader (tested on fake data) and an `inspect`
command that prints only the column headers and row count. T2: Ian runs `inspect` on the
real export and reports the headers. T3 maps those headers and writes the file. T4: Ian
runs it and checks counts. T1 does not depend on the Mac app and can move earlier if Ian
wants the migration sooner.

### R1. Stop here: re-evaluate with Ian — checkpoint

After the migration, Ian moves daily use to SpielPasswords. Before sync hardening, the
iOS app, Touch ID, or distribution are sliced, the director and Ian go through what daily
use has shown.

### S. Sync hardening, I. iOS app, D. Distribution

Not planned yet. See `DESIGN.md` → Release plan.
