# Security Policy

## Reporting a vulnerability

Do not open a public issue for a suspected vulnerability. Report it privately
through GitHub's private vulnerability reporting: open the repository's
Security tab and choose "Report a vulnerability". Use the subject
`SpielPasswords security report`. Include the affected version or commit,
impact, reproduction steps, and any suggested mitigation. Do not include real
passwords, keys, tokens, or a real `.spielpasswords` database.

You should receive an acknowledgement within seven days. Please allow time to
investigate and coordinate a fix before publishing details. This process does
not promise a bounty or a particular resolution timeline.

## Security design

`DESIGN.md`, under Storage and then Encryption, describes how the database file
is protected. In short: the master password is turned into a key with
PBKDF2-HMAC-SHA256, with the iteration count calibrated by `CCCalibratePBKDF`.
That key wraps a random data key with AES Key Wrap. The data key encrypts the
records with AES-256-GCM, and the plaintext file header is authenticated by the
same GCM tag.

A forgotten master password cannot be recovered. There is no reset, no backdoor,
and no server that holds a copy. If the password is lost, the data is lost.

## Supported releases

SpielPasswords is in development and has no tagged releases yet. Until the first
tagged release, only the current default branch is evaluated for security fixes.
After tagged releases begin, only the latest release receives security fixes;
older releases and development branches are unsupported. Upgrade to the latest
supported revision before reporting a problem that may already be fixed.

Security support applies to the macOS app and the `SpielPasswordsCore` package.
The iOS app is not built yet.
