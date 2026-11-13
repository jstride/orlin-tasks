# winget Distribution

This document tracks what Orlin Tasks needs before publishing Windows releases
through winget.

## Prerequisites

Before submitting to winget:

- Publish a production GitHub Release for a `vX.Y.Z` tag.
- Attach SignPath-signed Windows release archives containing the full Flutter
  `Release` directory for x64 and ARM64.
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
- Nested installer entries for `x64` and `arm64`.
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

GitHub/winget artifacts use SignPath Foundation Authenticode signing and must be
timestamped and verified before release. Microsoft Store MSIX submissions follow
a separate path and are re-signed by Microsoft after certification. Unsigned
package-rehearsal artifacts are never eligible for winget submission.

The first manifest is submitted manually after both architecture packages have
been installed and verified. Later updates may be automated with a fine-grained
token or GitHub App limited to Orlin's winget fork; release workflows must not
receive broad access to the maintainer's other repositories.

