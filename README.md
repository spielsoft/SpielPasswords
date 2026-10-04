# SpielPasswords

SpielPasswords is a small password manager for Apple platforms. It keeps your
records in one encrypted file that you choose, so the file can sit in iCloud
Drive or any folder you sync. There is no server and no account.

It stays small on purpose. A record is a few text fields. You make up your own
passwords, and copy and paste is enough to use them.

## Status

The Mac app is complete. An iOS app, built from the same code, is not done yet.

## Features

- One encrypted `.spielpasswords` file, stored where you choose.
- Several databases open at once, one per window, such as a personal one and a work one.
- Searchable list of records, filtered by all fields or by one field.
- Several logins (user name and password) under one account name.
- Notes on each record, and a link to the record's website.
- Select several records and delete them together.
- Copy records between databases by dragging, or by copy and paste. Records that share
  an account name are shown in pink.
- Unlock with Touch ID, in builds signed with a development team (see `BUILDING.md`).
- Locks when the Mac sleeps, when the screen locks, and when the app quits. An edit in
  progress is kept as a pending edit and reopens when you unlock.
- Change the master password.
- Double-clicking a database file in Finder opens it.
- Sync through whatever moves the file, such as iCloud Drive. Each save merges what
  other devices and accounts changed, so a database can be used from several places.
- A database that this account cannot write opens read-only, with a note saying why.
- Export to a plain JSON file, so your data stays readable without the app.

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
   sudo chmod +a "group:staff allow read,write,append,delete,readattr,writeattr,readextattr,writeextattr,readsecurity" /Users/Shared/SpielPasswords/*.spielpasswords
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
- [`AGENTS.md`](AGENTS.md) describes how work is carried out.
- [`SLICES.md`](SLICES.md) lists the open work and how a slice runs.
- [`BUILDING.md`](BUILDING.md) explains how to build and run the app.
- [`CONTRIBUTING.md`](CONTRIBUTING.md) explains how to contribute.
- [`SECURITY.md`](SECURITY.md) explains how to report a vulnerability.
- [`TRADEMARKS.md`](TRADEMARKS.md) covers the name and icon.
- [`assets/spielpasswords-logo.md`](assets/spielpasswords-logo.md) specifies the logo.

## License

SpielPasswords is licensed under the Apache License 2.0; see
[`LICENSE`](LICENSE). The name and icon are not licensed by it; see
[`TRADEMARKS.md`](TRADEMARKS.md).
