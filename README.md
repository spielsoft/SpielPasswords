# SpielPasswords

SpielPasswords is a password manager for Mac, iPhone and iPad. Keep separate
password databases for different parts of your life, with several logins grouped
under each account. Each database is an encrypted `.splpwd` file stored where you
choose. SpielSoft has no password server and requires no SpielSoft account.

## Platforms and release status

- macOS 26 or later on a Mac with Apple silicon, using the native Mac app.
- iOS and iPadOS 26.5 or later, using the universal iPhone/iPad app.

The Mac, iPhone and iPad apps are implemented from shared code. App Store release
preparation is underway; final device acceptance and distribution validation remain
open. See [`DEVICE-SUPPORT.md`](DEVICE-SUPPORT.md) for the evidence and remaining
release checks. Successful builds alone do not establish that every supported device
has been tested.

## Features

- Independent encrypted database files for personal, work or other use. Keep them
  locally, in iCloud Drive, or in another synced folder you choose.
- Several logins under one account name, each with its own user name, password and
  info field, plus a shared website and account notes.
- Multiple open databases: separate windows on Mac and iPad, and a database list on
  iPhone. Copy records between databases; Mac and iPad also support dragging records
  between windows.
- Search across records or within a chosen field. Changes save as you edit, with Undo
  and Cancel available while editing.
- Master-password unlock, with optional Touch ID on supported Macs or device
  authentication on iPhone and iPad (Face ID, Touch ID or the device passcode).
  Device unlock requires appropriate signing; see [`BUILDING.md`](BUILDING.md).
- Automatic locking on Mac sleep/screen lock and app quit. On iOS, databases lock
  when the device locks, when the app is closed, or on return after more than five
  minutes away. Short app switches allow copying and pasting into another app.
- File-based sync: each save merges changes from other copies. Your chosen storage
  provider moves the encrypted file between devices; keep a separate backup too.
- Read-only access when a database cannot be written, and Save As recovery if a save
  fails.
- JSON export for moving records to another tool. Exports are unencrypted and need
  the same care as the passwords they contain.

SpielPasswords does not generate passwords or provide browser AutoFill. You supply
your passwords and copy the values you need. A forgotten master password cannot be
recovered by SpielSoft; optional device unlock is not a substitute for keeping it safe.

## Build

See [`BUILDING.md`](BUILDING.md) for prerequisites, configuration, and how to
build and run.

## Sharing a database between accounts on one Mac

Several user accounts can use the same database at once; each save merges what the others
changed. The file must be writable by every account, and stay so after each save:

1. Make a folder for shared databases, not `/Users/Shared` itself (its sticky bit stops one
   account replacing another account's file):

   ```sh
   mkdir -p /Users/Shared/SpielPasswords
   chgrp staff /Users/Shared/SpielPasswords
   chmod 0770 /Users/Shared/SpielPasswords
   chmod +a "group:staff allow list,add_file,search,add_subdirectory,delete_child,delete,readattr,writeattr,readextattr,writeextattr,readsecurity,file_inherit,directory_inherit" /Users/Shared/SpielPasswords
   ```

   Databases created in the folder inherit write access for every account in `staff`.

2. A database moved or copied into the folder keeps its old permissions. Give it the same
   access (with `sudo` if another account owns it):

   ```sh
   sudo chmod +a "group:staff allow read,write,append,delete,readattr,writeattr,readextattr,writeextattr,readsecurity" /Users/Shared/SpielPasswords/*.splpwd
   ```

3. Check with `ls -le /Users/Shared/SpielPasswords`: each file shows a
   `group:staff allow …` line. An account that cannot write a database opens it
   read-only and says why.

## Importing a CSV

The app has no importer. `Tools/CSVImportExample` is a small command-line example that
imports a CSV exported from another password manager or a spreadsheet into a new
database through `SpielPasswordsCore`. Run its tests with
`cd Tools/CSVImportExample && swift test`.

## Security

See [`SECURITY.md`](SECURITY.md) for how to report a vulnerability and how the
database file is protected. A forgotten master password cannot be recovered.

## Documents

- [`DESIGN.md`](DESIGN.md) records the product and technical decisions.
- [`BUILDING.md`](BUILDING.md) explains how to build and run the app.
- [`DEVICE-SUPPORT.md`](DEVICE-SUPPORT.md) records device coverage and release checks.
- [`CONTRIBUTING.md`](CONTRIBUTING.md) explains how to contribute.
- [`SECURITY.md`](SECURITY.md) explains how to report a vulnerability.
- [`TRADEMARKS.md`](TRADEMARKS.md) covers the name and icon.
- [`assets/spielpasswords-logo.md`](assets/spielpasswords-logo.md) specifies the logo.

## License

SpielPasswords is licensed under the Apache License 2.0; see
[`LICENSE`](LICENSE). The name and icon are not licensed by it; see
[`TRADEMARKS.md`](TRADEMARKS.md).

## Report an issue

Report bugs and request features in [SpielPasswords GitHub Issues](https://github.com/spielsoft/SpielPasswords/issues). For a bug, include the app and OS versions, steps to reproduce, and what you expected and observed. Use fictional examples. Keep passwords, private files and identifying screenshots out of reports.

[Privacy policy](PRIVACY.md)
