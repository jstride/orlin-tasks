# winget Distribution

This document tracks what Orlin Tasks needs before publishing Windows releases
through winget.

## Prerequisites

Before submitting to winget:

- Publish a production GitHub Release for a `vX.Y.Z` tag.
- Attach a Windows release archive containing the full Flutter `Release`
  directory.
- Include checksums for release artifacts.
- Confirm the executable icon, SQLite DLL and secure-storage plugin DLL are
  present in the archive.
- Decide whether the app is distributed as a portable zip, MSIX or installer.

Version 1 can start with a simple archived Windows release, but an installer or
MSIX may provide a better user experience once signing is ready.

## Package Identity

Choose stable package metadata before first submission:

- Package identifier, for example `Orlin.OrlinTasks`.
- Package name, for example `Orlin Tasks`.
- Publisher name.
- Description focused on privacy-first CalDAV tasks.
- Project URL and license URL.
- Release notes URL.

The package identity should not change casually after publication.

## Manifest Requirements

The winget manifest needs:

- Version matching the production release tag.
- Download URL for the release artifact.
- SHA256 hash of the artifact.
- Installer type.
- Architecture, initially `x64` for Windows desktop builds.
- License metadata.
- Tags such as `tasks`, `caldav`, `productivity` and `privacy`.

Generate and validate manifests with `wingetcreate` or the current winget
submission tooling.

## Submission Flow

1. Create and verify a production GitHub Release.
2. Generate the winget manifest from the release artifact.
3. Validate the manifest locally.
4. Submit a pull request to `microsoft/winget-pkgs`.
5. Respond to validation feedback.
6. Update `README.md` with installation instructions after approval.

Do not submit alpha, beta or daily builds to winget.

## Signing

Unsigned builds may trigger Windows trust warnings. Before broad distribution,
document and configure code signing through the protected production release
environment.

