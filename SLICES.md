# SpielPasswords Implementation Slices

This is the work plan. `DESIGN.md` says what to build and `AGENTS.md` says how work is
done; this file lists the open work and how a slice runs. Each slice is done by one agent,
briefed and then reviewed by the director. The owner settles anything the two cannot
agree on. The core package and the Mac app are built, released as the macOS MVP (version 0.1);
what remains is below.

## Open work

Every app slice cleans up its verification
builds: `lsregister -u` each built app, then delete it. A stray build with the default
type identifier takes the `.spielpasswords` extension away from the owner's build.

- [ ] S6. Stop: the owner tests sharing across accounts and devices — checkpoint
- [ ] iOS app (phase I) — deferred
- [ ] Distribution (phase D)

## S6. Stop: the owner tests sharing across accounts and devices — checkpoint

The owner uses one database from three accounts on this Mac, and in a shared iCloud folder if
there is one. The director collects any problems into new slices.

## iOS app (phase I)

Deferred until the owner needs it on iOS and has the SpielSoft Apple Developer account:
installing on an iPhone outside the App Store means a development install, which is
impractical for daily use. Not planned yet. See `DESIGN.md` → Release plan and →
Interface → iOS.

## Distribution (phase D)

Not planned yet. See `DESIGN.md` → Release plan.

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
- Fixtures use obviously fake values. No `.spielpasswords`, `.csv`, or export file is added.
- No change outside the slice's files. No new third-party dependencies.
- Public names match the ones already in the code.
