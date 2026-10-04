# Contributing

Thank you for improving SpielPasswords. Contributions should preserve the
decisions in `DESIGN.md` and follow the process in `AGENTS.md`. `SLICES.md`
lists the open work and how it is split into bounded steps.

## Workflow

1. Open an issue before a large behavior or architecture change. A change that
   contradicts `DESIGN.md` must update `DESIGN.md` in the same pull request, and
   the owner must agree to it first.
2. Create a focused branch.
3. Run `swift test` in `SpielPasswordsCore`, and build the app as described in
   `BUILDING.md`.
4. Submit a pull request that explains the user-visible result, how you
   checked it, and any remaining risks.

## Project rules

- **Core first.** Data behavior (model, file format, encryption, merge, search,
  export) belongs in the `SpielPasswordsCore` package and is tested there with
  Swift Testing and `swift test`. The app target holds views, lifecycle,
  Keychain, and file access only. If a view needs a rule, the rule moves into
  the core.
- **Test-driven.** Write one behavior test through the core's public interface,
  see it fail, then make it pass. No test launches the app.
- **Encryption and merge need a test for every path.** They carry the risk of
  data loss. Cover wrong passwords, corrupted files, and tombstones meeting
  older copies, along with the normal paths.
- **No real credentials.** Never commit real passwords, keys, or tokens.
  Fixtures use obviously fake values.
- **No password data.** Never commit a `.spielpasswords` database, a JSON
  export, or a CSV file. `.gitignore` blocks them; do not work around it.
- **No local configuration.** Never commit `Config/Local.xcconfig`. It holds
  your own bundle identifier prefix and Apple team.

Contributions must be original or otherwise legally compatible with the
repository's Apache License 2.0. Unless explicitly stated otherwise, an
accepted contribution is licensed under Apache-2.0 as described in `LICENSE`.

## Developer Certificate of Origin

Every commit must include a `Signed-off-by` trailer certifying the
[Developer Certificate of Origin 1.1](https://developercertificate.org/). Add
it with:

```sh
git commit --signoff
```

The sign-off uses your real name and an email address you are authorized to
use. By signing off, you certify that you have the right to submit the change
under the project's license. Fix a missing sign-off before review; a separate
contributor license agreement is not required.
