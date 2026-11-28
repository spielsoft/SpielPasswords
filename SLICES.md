# SpielPasswords Implementation Slices

This is the work plan. `DESIGN.md` says what to build and `AGENTS.md` says how work is
done; this file lists the open work and how a slice runs. Each slice is done by one agent,
briefed and then reviewed by the director. The owner settles anything the two cannot agree
on. The core package and the Mac app are built, released as the macOS MVP (version 0.1);
what remains is below.

## Open work

Every app slice cleans up its verification builds: `lsregister -u` each built app, then
delete it. A stray build with the default type identifier takes the `.splpwd`
extension away from the owner's build.

- [ ] B5. Save each change as it is made, with Undo and Cancel while editing
- [ ] B6. A failed write offers Save As
- [ ] I8. Stop: the owner tests on iPhone and iPad — checkpoint
- [ ] B7. Embedded Mac Touch ID request
- [ ] I9. Device coverage and adaptive-layout acceptance
- [ ] Distribution (phase D)

## iOS app (phase I)

The iOS app is built on the `feature/ios` branch, slice by slice, from `DESIGN.md` →
Interface → iOS and the iOS bullets in Unlock and lock and in Sync and conflicts. The app
layer is shared: the sessions, file access, unlock screen, banners, sheets, record
browser, detail, and edit views compile for both platforms, and Mac-only flows sit in
`#if os(macOS)` extensions. The iOS app's main window is one three-column split view
(`DatabaseSplitView`): the database list, the selected database (unlock screen, then
records), and the selected record; an iPad window for one database shows the shared
`ContentView`. Sharing the app layer will expose limits and bugs in
the Mac app; each becomes a fix slice here, and the owner re-checks the Mac app at every
install. Every slice builds both platforms and runs on the
iOS Simulator; nothing launches the Mac app.

## B5. Save each change as it is made, with Undo and Cancel while editing

- **What:** `DESIGN.md` → Detail, edit mode, the iOS Edit paragraph, and Unlock and lock.
  A field is saved when it loses focus; logins are saved as they are added, removed, or
  reordered; Escape puts back the field being typed in; Undo and Redo cover the edit;
  Cancel (⌘.) puts the record back as it was at Edit; a blank or taken account name
  disables every other field; a new record is written when its name is saved. A lock,
  quit, or window close ends the edit, so nothing is kept across them: the pending edit
  (`PendingEdit`, `PendingEditStore`), the background snapshot, the earlier-edit notice,
  and the quit and close questions about edits go. A change made elsewhere to the record
  being edited shows at once and clears the edit's history.
- **Done:** Core tests for the edit rules (what a field save writes, the name rule, undo
  and redo, Cancel, a new record, a change or deletion from elsewhere); both platforms
  build; checked on the iOS Simulator and by the owner on the Mac.

## B6. A failed write offers Save As

- **What:** `DESIGN.md` → Sync and conflicts (the failed-write bullet) and Unlock and lock.
  A failed write keeps the change in the open database, and the alert says why and offers
  Save As…, which writes the open database to a new file that becomes the open one. A
  notice stays until a write succeeds. Lock, closing the window, and quitting ask Save
  As… or Discard Changes while changes are unwritten; a lock that cannot ask discards
  them and a notice after unlocking says how many records lost changes.
- **Done:** Core tests for anything the core gains; both platforms build; checked on the
  iOS Simulator and by the owner on the Mac.

## I8. Stop: the owner tests on iPhone and iPad — checkpoint

The owner uses the iOS app on a device with real databases, including the lock rule: a
device lock, a short switch, and more than 5 minutes away. The director collects any problems, on iOS or on the Mac, into new slices.

## B7. Embedded Mac Touch ID request

- **What:** Replace the separate Mac authentication dialog with Apple's embedded Touch ID
  control in the unlock window. Keep the existing protected Keychain items and one-touch
  sharing across databases. Cancel on master-password choice, loss of the active window,
  lock, close and quit; never let a late result unlock a closed or relocked session.
- **Done:** Mac arm64/x86_64 and iOS Release builds pass; lifecycle and security reviewed;
  owner verifies inline Touch ID, Use Master Password, cancellation, multiple databases,
  and Command-Q on a signed Mac build. No live owner database is opened by agent tests.

## I9. Device coverage and adaptive-layout acceptance

- **What:** Close the device-readiness matrix in `DEVICE-SUPPORT.md`: small and large
  phones, the wide/folding phone, small/standard/large iPads, resized and multiple windows,
  plus Mac regression. Preserve selected records and edits across size-class transitions.
- **Evidence so far:** Mac and universal iOS Simulator Release builds pass; 374 core tests
  pass. The compatible iPhone Duo runtime is installed as of 2026-11-07. These are build
  and inventory results, not full device acceptance. A 2026-11-07 manual pass is recorded
  in `DEVICE-SUPPORT.md`; Command-E/Done/New/Cancel, basic Command-F focus on iPadOS 26.5, and limited Tab traversal now pass; full keyboard/VoiceOver checks and remaining device cases stay open. Ian reports the current Mac and phone work well.
- **Done:** Every applicable matrix row has recorded evidence; iPad and wide-phone flows
  are accepted by Ian; any layout or lifecycle findings are fixed and rechecked. Signed
  archives and store submission checks remain part of Distribution.

## Distribution (phase D)

Not planned yet. See `DESIGN.md` → Release plan. It includes the export-compliance answer
(`ITSAppUsesNonExemptEncryption`).

## How a slice runs

1. **Brief.** The director gives the agent one slice, plus anything learned since the
   slice was written.
2. **Read.** The agent reads `AGENTS.md`, the `DESIGN.md` sections the slice names, and the
   code the slice touches. Nothing else is needed.
3. **Agree on the method.** Each slice proposes a method. If the agent thinks the method is
   wrong or a better one exists, it stops before writing code and reports
   `DISAGREE: <what and why>`. The director answers. If the two still disagree after one
   exchange, that is a stop condition: the director takes both positions to the owner.
4. **Build test-first.** Write one behavior test through the public interface, run it and
   see it fail, then make it pass. Repeat for the next behavior.
5. **Stay in scope.** Do not touch files outside the slice, and do not decide things that
   `DESIGN.md` and the slice leave open. When something unexpected comes up, stop and
   report `QUESTION: <what>`.
6. **Report.** End with: what changed (files), the test names added, the final `swift test`
   (or `xcodebuild`) result, and anything the director should look at. Do not commit.
7. **Review.** The director reads the diff and the test output and checks it against the
   review list below. Fixes go back to the same agent. The owner decides whether to commit,
   on the feature's branch (see `AGENTS.md` → Branches and commits).

### Review list

- Data rules live in `SpielPasswordsCore`; the app target only displays, calls the core,
  and does file and Keychain access.
- Every behavior has a test, and the test was seen failing first.
- Encryption and merge: every path in the slice has a test, including the failing ones.
- Fixtures use obviously fake values. No `.splpwd`, `.csv`, or export file is added.
- No change outside the slice's files. No new third-party dependencies.
- Public names match the ones already in the code.
