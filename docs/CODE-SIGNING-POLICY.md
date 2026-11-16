# Code signing policy

Orlin Tasks publishes official Windows builds from the
[`jstride/orlin-tasks`](https://github.com/jstride/orlin-tasks) repository.
Release signing is restricted to reviewed source and build definitions in that
repository.

## Current status

Windows release signing through SignPath Foundation is planned but not yet
active. The project must be public, have an initial downloadable release and be
accepted into the SignPath Foundation programme before this status can change.
Until then, package-rehearsal artifacts are test builds and are not public
releases.

When the application is accepted, the Windows release pages will state:

> Free code signing provided by SignPath.io, certificate by SignPath Foundation.

Microsoft Store MSIX packages use the separate Store signing process and are
re-signed by Microsoft after certification.

## Roles

- Committer and reviewer appointed by the project maintainer.
- Release signing approver appointed by Sindorin Pty Ltd.

Changes from other contributors require review before merge. Every production
signing request requires manual approval. Repository and SignPath accounts used
for these roles must have multi-factor authentication enabled.

## Signed artifacts and provenance

- GitHub Actions builds Windows x64 and native ARM64 bundles from immutable
  release tags.
- SignPath origin verification is expected to restrict release signing to this
  repository and its protected production release policy.
- Only the project-owned `orlin_tasks.exe` is signed with the Orlin signing
  policy. Flutter and third-party DLLs remain upstream components and must not be
  re-signed as Orlin binaries.
- The workflow verifies a valid timestamped Authenticode signature before it
  creates the GitHub Release ZIP and SHA-256 checksums.
- The public release workflow also creates WinGet manifests whose URLs and
  hashes refer to those signed GitHub Release ZIPs.

## Privacy and system changes

Orlin Tasks does not send information to a networked system unless the user
configures or requests the relevant operation, such as synchronization with a
CalDAV server chosen by the user. See the [privacy policy](../PRIVACY.md).

The application stores its settings, local task data and encrypted credentials
in the current user's profile. A WinGet portable installation adds an
`orlin-tasks` command alias and an uninstall registration. `winget uninstall`
removes the installed program files; user data is retained unless the user
removes it separately.
