# Device support and release gate

Assessed 2026-11-06 on `feature/ios` at `8ed03be`. This is a validation plan,
not a declaration that every listed configuration has passed. The owner's Mac and
phone are working well in daily use; record their exact models and OS versions at
acceptance. `DESIGN.md` remains the authority for product behavior.

## Support boundary

The minimums are macOS 26 and iOS/iPadOS 26.5 (approved by Ian on 2026-11-07). Support the native Mac app
and the iPhone/iPad universal app on devices that run those systems. Do not widen
scope to watchOS, tvOS, visionOS, Catalyst, or a separate Android/web app for this
release. Apple-silicon Macs use the native Mac build. Both arm64 and x86_64 Release builds pass. Intel support still needs a real
compatible Mac check before it is claimed; compilation alone is insufficient.

The project already targets iPhone and iPad (`TARGETED_DEVICE_FAMILY = 1,2`), supports
phone portrait/landscape and all iPad orientations, and declares multiple scenes.
iPad implementation already exists: three columns, compact collapse, a regular-width
login grid, a native edit form, and separate database windows. It needs acceptance
coverage rather than a second tablet app.

## Engineering plan for the remaining issues (2026-11-07)

Work stays on `feature/ios`, uncommitted until Ian requests a commit. Separate source
ownership lets reviews and builds run independently; only the coordinating agent operates
simulators, so tests do not fight over focus or device state.

1. **Keyboard routing (keyboard subagent).** Trace Command-E through scene, toolbar and
   text-input focus. Route native commands to the active database/scene; reuse existing
   availability guards. Check New/Open Database, New Record, Edit, Done and Cancel,
   including a focused text field and a disabled command. Avoid global key interception
   and duplicate shortcuts. Acceptance: reproduce the failure, then verify Command-E and
   the other commands against actual simulator state.
2. **Accessibility/focus (accessibility subagent).** Review short-height unlock, password
   and error focus, large text, About, semantic labels and contrast. Make small shared-view
   changes only where a concrete failure is demonstrated. Acceptance: compile both
   platforms; inspect live accessibility elements and verify focus/scroll reachability.
   Do not treat an accessibility-tree inspection as a spoken VoiceOver pass.
3. **Adaptive windows (adaptive-windows subagent).** Check selection/edit preservation
   when columns collapse or expand, different databases in different scenes, and stale
   restored-scene identifiers. Fix demonstrated navigation/lifecycle defects, preserving
   existing data and lock semantics. Acceptance: iPad resize/rotation, Duo open/closed
   transition while text is being edited, and independent database windows.
4. **Integration (coordinating agent).** Review the combined diff, run core tests and
   Release builds, then use a separately identified simulator app with synthetic databases.
   Check minimum iOS 26.5 plus representative 27.2 phone/iPad/Duo cases. Record each result
   and failure against the matrix; fix findings and repeat affected checks. Clean up demo
   apps, disposable simulators and build registrations after testing.
5. **Release gate (Ian plus coordinating agent).** Real hardware verifies biometric
   unlock, external keyboard/VoiceOver usability, provider sync/offline recovery and all
   scenes locking. Signed device/Mac archives and store compliance remain a separate gate.
   No source inspection or simulator result silently closes these hardware requirements.

## Current evidence

- macOS Release build: passed with Xcode 27.2, signing disabled; no Mac app launched.
- Universal iOS Simulator Release build: passed with Xcode 27.2, signing disabled.
- Core suite: 374 tests in 24 suites passed. Tests do not launch the app.
- Simulator inventory rechecked 2026-11-07: iOS 26.5, 27.0, general 27.2, and the
  device-specific iOS 27.2 runtime for iPhone Duo are installed. A Duo simulator is
  booted, resolving the earlier incompatible-runtime blocker. Outer/inner layout and edit continuity passed the manual checks below;
  partially folded poses and side-mounted control interactions remain pending.
- Available coverage includes iPhone 13 mini, standard and Max phones, iPad mini,
  11-inch tablets, and 13-inch tablets. This is enough to start the representative
  layout/accessibility matrix without further simulator downloads.
- iOS 26.5 is the deployment and minimum-version testing floor. Intel Mac and
  real-device checks remain separate from this simulator inventory.
- Existing B5/B6 slice checkboxes remain open although their implementation commits
  are present. Close them only after the stated acceptance checks pass.

## Accessibility and keyboard source pass (2026-11-06)

Source changes now compile for both platforms. The selected manual checks below have
run; a complete accessibility and keyboard pass remains pending:

- iOS grid and website copy controls reuse the existing 44 × 44 point copy button.
- iOS accessibility text sizes use stacked login cards even in a regular-width window.
- iOS editor: ⌘Return finishes, Escape cancels. Record view: ⌘E edits; record list: ⌘N
  creates a record. Scene shortcuts: ⌘⇧N creates a database, ⌘O opens one. Disabled-action
  guards still apply. Tab/Shift-Tab traversed Account Name and Website URL; full
  traversal and Full Keyboard Access remain pending.
- iOS unlock form is scrollable for software-keyboard/landscape height constraints.
- About keeps its fixed Mac layout; iOS wraps within the available width.

Already present in source: explicit credential labels/values (including login position and
empty values), labeled copy controls, copy/error announcements, duplicate-name text in
addition to color, adaptive text colors, native text selection and native login reorder/delete
controls. These are source observations, not proof of a VoiceOver pass. Only synthetic fixtures were inspected. Remaining acceptance covers full focus
traversal, VoiceOver reading/actions, largest text sizes, and screen/keyboard fit on the matrix.

## Manual simulator pass (2026-11-07)

Tested the working-tree changes above `8ed03be` with Xcode 27.2. A separate simulator
bundle ID (`com.spielsoft.SpielPasswords.DeviceAcceptance`) isolated preferences and files.
A temporary helper used the core public API to create eight obviously synthetic records
per database inside each test container. No owner database or installed Mac app was opened.

| Check | Result and limit |
|---|---|
| Debug simulator / Release device deployment settings | Both resolve `IPHONEOS_DEPLOYMENT_TARGET = 26.5`; built simulator `MinimumOSVersion` is 26.5 |
| macOS Release / universal simulator Release / isolated test build | Passed; signing disabled |
| Core suite | 374 tests in 24 suites passed |
| iPhone 17 Pro, iOS 26.5 | Launched, restored synthetic bookmark, unlocked and displayed two-login detail |
| iPhone 13 mini, iOS 27.2 | Launched/unlocked; long-credential cards visible; rotation retains selected record. Landscape keyboard obscures the lower unlock action until scrolling/dismissal; full keyboard-only traversal remains pending |
| iPad Air 13-inch (M4), iPadOS 27.2 | Open/unlock/list/detail/edit passed; selected record survives rotation. Largest text setting (11) switches to readable stacked cards with wrapped values. Reset text size to original 3 afterwards |
| iPhone Duo, iOS 27.2 | Outer display unlock and cards passed; opening uses the regular grid, closing returns to cards with selected record retained. Editor stays open across open-to-closed transition, with Cancel/Done visible |
| Initial keyboard subset on iPad | Command-E failed in this initial pass. The integrated follow-up below records the fix and successful rechecks; full traversal remains pending |
| Accessibility semantics | Inspected named fields, login positions, empty values, reorder actions and copy controls through the simulator accessibility tree. This is not a spoken VoiceOver navigation pass; regular grid is exposed as a Logins container and needs deeper live traversal verification |

Screenshots containing only synthetic data are in ignored
`design/device-readiness/2026-11-07/`. Simulator keyboard capture and the iPad text size
were restored after inspection. The initial disposable iPad on 26.5 did not finish booting during that pass.
A subsequent integrated pass on the existing iPad Pro 11-inch (M5), iPadOS 26.5,
launched, restored the synthetic bookmark, unlocked using software-keyboard Go, and
displayed the selected record successfully.

Next concrete tasks after the initial pass: complete keyboard commands and
VoiceOver reading/actions; iPad narrow window and multiple scenes; edit typed text during
Duo folding and partially-open poses; minimum-version iPad; real-device sync, authentication
and signed archive validation. The integrated results below supersede completed items; unrecorded checks remain pending.

## Integrated fixes and follow-up evidence (2026-11-07)

The implementation plan above was executed by the coordinating agent and bounded keyboard,
accessibility and adaptive-window subagents, with independent source review. No commits or
pushes were requested. All simulator files and credentials were explicitly synthetic.

- **Keyboard:** native `UIKeyCommand` registration belongs to the owning window. Its
  coordinator updates enabled actions, removes its own registrations on detach, and rechecks
  guards at dispatch. UIKit copies commands, so dispatch uses a supported `propertyList`
  token resolved only inside that window, rather than a subclass-held closure. A neutral
  responder claims an otherwise unowned keyboard; existing text/search focus stays intact.
  There are no invisible shortcut buttons, global key interception, or diagnostic polling.
- **Forms:** unlock offers Go; password forms offer Next/Go, initial focus and validation
  focus. Return advanced the New Database form, then showed the empty-password error.
- **Window identity:** one data-driven window group handles list and standalone windows.
  A standalone Work window reopened locked with the correct identity after backgrounding
  and process termination on iPadOS 27.2. Scene state only reconnects sessions already
  restored/authorized by AppState. File location and unique database identity cover moves;
  ambiguous or forgotten databases fall back safely. Offline moves, Save As and window reuse
  still need full live acceptance, rather than being inferred from this relaunch check.
- **Density:** the 11-inch iPad revealed that a regular size class can still leave a narrow
  detail pane. iOS now uses cards below 640 points of actual detail width, as well as for
  compact width or accessibility text. Wider normal-text panes retain the grid.

Verified with the final adapter: Open picker, Edit after unlock/selection, Done, New Record,
Cancel and re-entering Edit after a text field loses focus on iPadOS 27.2. Tab and Shift-Tab
moved between Account Name and Website URL; Cancel restored the fake edits. About blocked
Edit/New Record, and dismissal left the selected record intact. The diagnostic-free build
also passed New Database and empty-password validation on 27.2, and Go unlock, selected
record, Command-E and Command-Return on the minimum iPadOS 26.5. Full Keyboard Access and
spoken VoiceOver are still pending. The final 640-point density rule rendered readable
credential cards on the 11-inch iPad running 26.5. The later focused simulator check below
closes basic Command-F acceptance. Simulator keyboard capture must stay off during setup
and observation, and be used only momentarily to send the actual shortcut/test key.

Final Mac arm64 and Intel x86_64 Release builds passed, signing disabled. The universal
simulator Release build passed. The core suite remains 374 tests in 24 suites passed;
no core behavior changed after that run. Real Intel hardware, device authentication,
provider synchronization and signed distribution checks remain open.

## Representative acceptance matrix

One device from each class is enough initially; test layout boundaries rather than
every model name. Every unrecorded result below is pending.

| Class | Configurations | Required evidence |
|---|---|---|
| Mac | 720 × 420 minimum window, normal laptop window, large desktop; light/dark | Browse/edit, scrolling, keyboard shortcuts, two databases, lock and reopen; arm64 Release plus x86_64 if offered |
| Small phone | SE 3rd generation / 375-point width; portrait and landscape | Keyboard-visible forms and unlock; all commands reachable, no clipping |
| Normal/large phone | Current standard and Max; oldest supported and latest available OS | Browse/search/detail/edit, rotation, safe areas and keyboard dismissal |
| Wide/folding phone | Duo outer, inner, partially folded, side-by-side; rotate and fold while editing | No lost record/selection/focus; controls avoid system bars/fold; same operations available throughout |
| Small tablet | iPad mini, portrait and landscape | Column collapse/expansion, long credentials, sheets, keyboard |
| Standard tablet | 11-inch / base iPad, full screen and narrow resized window | Three/two/one-column navigation, touch and hardware keyboard |
| Large tablet | 13-inch iPad, window resizing, multiple scenes, external display if available | Two databases/windows, cross-window copy, lock all scenes, restoration after termination |

For phones/tablets also run large accessibility text, VoiceOver, light/dark appearance,
and a hardware keyboard where available. Check the largest supported text sizes without
hiding essential controls; text being selectable is not a substitute for testing VoiceOver.

## Focused work before green

1. **Exercise adaptive navigation.** With a synthetic database selected and a record open,
   repeatedly resize/rotate between compact and regular widths. Repeat during editing,
   search, a delete confirmation, export, Save As, and a password-change sheet. Preserve
   the database, selected record and typed text; keep Done/Cancel and Back reachable.
   Review `DatabaseSplitView`, `RecordBrowserView.CompactColumn`, and `DatabaseSceneView`.
   Dedicated database scenes persist file location and database identity to reconnect
   only to sessions already restored by AppState. Ambiguous or forgotten databases offer
   Show Databases. Basic relaunch passed; moved-file and window-reuse checks remain required.
2. **Check detail density.** `RecordDetailView` now chooses cards below 640 points
   of actual iOS detail width, at compact size class, and at accessibility text sizes.
   The 11-inch iPad check passed; extend coverage to resized windows and all matrix
   classes with long unbroken credentials and multiple logins.
3. **Check forms, menus, and popovers.** New Database, unlock, Change Master Password,
   export and Save As must work with software/hardware keyboards and in short landscape
   windows. About now wraps on iOS; check narrow safe areas and large text.
   Use system margins and toolbar placements, including on Duo.
4. **Verify data and lifecycle with real hardware.** Test Mac ↔ iPad ↔ phone edits,
   offline/reconnection, delayed/evicted iCloud files, conflict/deletion, and a refused
   write with Save As. Verify device authentication, screen lock, background/return,
   all-scene privacy cover, termination and reopen. Simulators cannot prove biometrics,
   storage-provider synchronization, or physical fold/external-keyboard behavior.
5. **Run final distribution checks separately.** Signed Release archive validation for
   macOS and generic iOS device, correct Apple team/Keychain entitlements, privacy
   manifest and disclosures, encryption/export-compliance declaration, icons, version/build
   numbers, privacy/support URLs, and phone/tablet store screenshots. Do not mark App Store
   readiness from unsigned simulator builds. Keep Distribution open until these pass.

## Green means

Record device/model, OS, commit, date, tester, and outcome for each matrix row. Store
only screenshots of explicitly synthetic data under ignored `design/`; never capture
owner records. All critical flows above must pass, with no data-loss, lock/privacy,
clipping or unreachable-command defect. A missing test is pending, not green. After
fixes, repeat affected rows and Mac/phone regression checks; then Ian accepts the iPad
and wide-phone behavior before the release candidate is submitted.

## Apple references

- [Design for iPhone Duo](https://developer.apple.com/videos/play/tech-talks/111466/):
  compact outer and regular inner layouts, safe areas, system controls and fold avoidance.
- [iPad resizing guidance](https://developer.apple.com/documentation/technotes/tn3192-migrating-your-app-from-the-deprecated-uirequiresfullscreen-key):
  dynamic scene resizing and rotation, rather than a full-screen-only assumption.

## Mac embedded Touch ID follow-up (2026-11-07)

Ian reported that the system Touch ID dialog blocks ordinary commands, including Quit.
The Mac unlock view now uses Apple's embedded authentication view with the
same protected Keychain access control and authentication context. Cancellation must end
that attempt immediately; a late result cannot unlock a closed/relocked session or reset
an unrelated password attempt. A successful authentication remains valid only long enough
to read the other already-open databases' protected keys. The iOS policy stays device-owner
authentication with its system UI. Signed-Mac checks of fingerprint success, cancellation,
multiple databases and Command-Q remain required; background builds cannot prove these.
No agent test opens the owner's database or exercises the owner's Keychain.

Validation for the inline change: unsigned Release builds passed for macOS arm64 and
x86_64 and for a generic iOS device. Five non-UI request-lifecycle checks passed with a
fake authentication owner: cancel before mount, cancellation while waiting, repeated
cancellation, mounted continuation, and preservation of a finished/shared context.
The harness compiles the actual request source and never instantiates an NSView or calls
authentication/Keychain APIs. The latest core run passed 374 tests in 24 suites. Independent
security/lifecycle review found no actionable defect. Actual signed-Mac Touch ID and Quit
acceptance remain open. At Ian's subsequent request, the signed universal Mac Release
build was installed at /Applications/SpielPasswords.app on 2026-11-07, with its signature
and Keychain access group verified. The app was left closed; no owner database was opened.

Owner follow-up: Ian reports the inline Touch ID presentation is basically good. The
redundant disabled master-password field and Unlock button are now hidden while Touch ID
is active; Use Master Password restores and focuses password entry. Mac signed Release
and universal iOS Simulator builds passed; the updated Mac app was installed and left closed.

## Command-F acceptance closed (2026-11-07)

On the iPad Pro 11-inch (M5) simulator running iPadOS 26.5, the current Release build was
installed with a separate bundle ID (`com.spielsoft.SpielPasswords.FindCheck`) and one
synthetic record. With the database unlocked and no search-field click, Command-F was
sent. Typing z then changed the record list to No matches / Nothing matches your search.
This proves the shortcut focused search and the following key filtered the database.
Capture was enabled only for the key bursts and confirmed off afterwards. The isolated
app, fake database, fixture generator and temporary build were removed. No product code
change was needed for this check. Ian separately confirmed Command-F works on macOS.
This closes basic full-screen iPadOS 26.5 Find focus; other device/accessibility acceptance
items remain as listed above.
