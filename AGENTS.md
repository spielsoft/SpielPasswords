# Agent Instructions

This is the process document: how work is carried out here. What SpielPasswords is and
the decisions that constrain it live in `DESIGN.md`.

## Before coding

Read this file and `DESIGN.md`. Open work is cut into bounded slices in `SLICES.md`,
which also says how a slice is briefed, escalated, and reviewed. A change that
contradicts `DESIGN.md` updates `DESIGN.md` in the same commit, after the owner agrees
to it.

## Where code goes

- Data behavior (model, file format, encryption, merge, search, export) belongs
  in the `SpielPasswordsCore` package and is tested there with Swift Testing and
  `swift test`.
- The app target holds views, lifecycle, Keychain, and file access only. If a view needs
  a rule, the rule moves into the core.

## Tests

- Test-driven: write one behavior test through the core's public interface, show it
  failing, then make it pass.
- Encryption and merge carry the risk of data loss, so every path through them is tested,
  including wrong passwords, corrupted files, and tombstones meeting older copies.
- No test launches the app.

## Credentials

- No real credentials ever enter this repository or a test fixture. Fixtures use
  obviously fake values.
- Never commit a `.splpwd` database (or legacy `.spielpasswords` file), a JSON export, or a CSV file. `.gitignore`
  blocks all three.
- Do not open, decrypt, or print the owner's real database, data exported from other
  apps, or exports. For import checks, report counts, column headers, and account names,
  never user names, passwords, or notes.

## Prototypes

Interface prototypes and logo concepts live in `design/`, which is kept on the owner's
machine and never committed (`.gitignore` blocks it). `DESIGN.md` is the decision; the
prototypes only illustrate it.

## Branches and commits

`main` holds one commit per finished feature. Each feature is developed on its own branch
(`feature/<name>`), where reviewed slices are committed as they land. When the owner has
tested the branch, it is merged into `main` as a single squashed commit whose message
describes the feature, and the branch is deleted.

Commit only when the owner asks. Stage only the files that belong to the change. Push only
when the owner asks.
