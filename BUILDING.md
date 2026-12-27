# Build SpielPasswords from Source

This is the clone-to-run guide. The repository does not distribute signed
application bundles.

## Prerequisites

- A Mac with Apple silicon and macOS 26 or later.
- Xcode 27 or later, which includes a Swift 6.2 or later toolchain.
- Git.

## Clone and run the core tests

```sh
git clone https://github.com/spielsoft/SpielPasswords.git
cd SpielPasswords
cd SpielPasswordsCore && swift test
```

The core package holds the record model, file format, encryption, merge,
search, and export. Its tests need no signing and no configuration.

## Configuration

The project builds and runs unsigned out of the box. `Config/Shared.xcconfig`
supplies `org.example` defaults for the bundle identifier prefix and the
database type identifier.

To use your own identity, copy the example file and edit the copy:

```sh
cp Config/Local.example.xcconfig Config/Local.xcconfig
```

Set these values in `Config/Local.xcconfig`:

- `SPIEL_BUNDLE_ID_PREFIX`: the reverse-DNS prefix for your bundle identifiers.
- `SPIEL_DATABASE_TYPE_IDENTIFIER`: the type identifier for `.splpwd`
  database files.
- `DEVELOPMENT_TEAM`: your Apple Developer team ID.
- `CODE_SIGN_IDENTITY[sdk=macosx*] = Apple Development`: uncomment it when you set a
  team. Without a team the default signs ad hoc, which is enough to run on your own Mac.

`Config/Local.xcconfig` is gitignored. Never commit it.

Keep the type identifier fixed once you have created databases. Macs use it to
recognize your database files, so changing it later stops them from being
recognized.

## Build and run

In Xcode, open `SpielPasswords.xcodeproj`, choose the `SpielPasswords` scheme
and the My Mac destination, and press ⌘R.

From the command line:

```sh
xcodebuild -project SpielPasswords.xcodeproj -scheme SpielPasswords \
  -destination 'platform=macOS' build
```

Add `CODE_SIGNING_ALLOWED=NO` for an unsigned command-line build.

## Try it with sample records

Debug builds add Add Sample Records to the Database menu. It fills the open
database with fake records, so you can try the app without entering any real
data. Release builds do not have this command.

## What needs a paid Apple Developer team

The app runs with the master password alone. Two things need a paid Apple
Developer team, and neither is needed to build and use the Mac app:

- Touch ID unlock, which stores the data key in the Keychain and needs a
  Keychain access group tied to your signing team (see
  `Config/Local.example.xcconfig`). A build without a team hides Touch ID.
- Distribution, meaning notarization or the App Store.

## iOS

The iPhone and iPad app requires iOS/iPadOS 26.5 or later. Use the iOS 26.5
Simulator runtime for minimum-version checks.

The iOS app builds and runs on the iOS Simulator without a team: choose an iPhone or iPad simulator in Xcode and press ⌘R, or add
`-destination 'generic/platform=iOS Simulator'` to the `xcodebuild` command above.

To run on an iPhone or iPad, set `DEVELOPMENT_TEAM` in `Config/Local.xcconfig`, choose the
device in Xcode, and press ⌘R. On the device, once:

- Turn on Developer Mode in Settings › Privacy & Security.
- After the first install, trust the developer in Settings › General › VPN & Device
  Management.

A development install from a free personal team expires after 7 days; one from a paid Apple
Developer Program team lasts up to a year. As on the Mac, device unlock (Face ID, Touch ID,
or the passcode) needs a team; without one the app unlocks with the master password alone.

## Keep data out of git

Never commit a `.splpwd` database or a JSON export. `.gitignore` blocks
both, along with CSV files. Use fake records when you test.
