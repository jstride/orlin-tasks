# winget Distribution

This document tracks what orlin tasks needs before publishing Windows releases
through winget.

## Chosen first-release format

The first WinGet submission uses the signed x64 and ARM64 portable ZIPs attached
to the production GitHub Release. WinGet downloads the matching architecture,
installs the complete Flutter bundle and registers `orlin-tasks` as a portable
command alias. This route does not depend on Microsoft Store publication.

An MSIX or conventional installer can replace the portable entry later, after
its install, upgrade, uninstall and notification behavior is proven. Changing
installer type requires explicit upgrade testing.

## Prerequisites

Before submitting to winget:

- Publish a production GitHub Release for a `vX.Y.Z` tag.
- Attach SignPath-signed Windows release archives containing the full Flutter
  `Release` directory for x64 and ARM64.
- Include checksums for release artifacts.
- Confirm the executable icon, SQLite DLL and secure-storage plugin DLL are
  present in the archive.
- Make the source repository and GitHub Release public so WinGet validation can
  download both archives.
- Set the protected `prod` environment variable `WINDOWS_PUBLISHER_NAME` to
  `Sindorin Pty Ltd`. Optionally set `WINGET_PACKAGE_ID`; otherwise the release
  workflow uses `Sindorin.OrlinTasks`.

## Package Identity

Choose stable package metadata before first submission:

- Package identifier, currently planned as `Sindorin.OrlinTasks`.
- Package name: `orlin tasks` (matches the name reserved in Partner Center).
- Publisher name, `Sindorin Pty Ltd`.
- Description focused on privacy-first CalDAV tasks.
- Project URL and license URL.
- Release notes URL.

The package identity should not change casually after publication.

## Manifest Requirements

The release workflow generates a three-file WinGet manifest containing:

- Version matching the production release tag.
- Download URL for the release artifact.
- SHA256 hash of the artifact.
- `zip` installer type with a nested `portable` executable.
- Nested installer entries for `x64` and `arm64`.
- License metadata.
- Tags such as `tasks`, `caldav`, `productivity` and `privacy`.

The generated YAML files are attached to the GitHub Release. Before the first
submission, validate them with current WinGet tooling and install them locally
on both x64 and ARM64 Windows devices.

The manifest follows Microsoft's
[archive/portable installer schema](https://github.com/microsoft/winget-pkgs/blob/master/doc/manifest/schema/1.12.0/installer.md).

## Submission Flow

1. Create and verify a production GitHub Release.
2. Download the generated WinGet YAML files from the same release.
3. Run `winget validate --manifest <manifest-directory>` and test with
   `winget install --manifest <manifest-directory>`.
4. Submit a pull request to `microsoft/winget-pkgs`.
5. Respond to validation feedback.
6. Update `README.md` with installation instructions after approval.

The workflow generates WinGet manifests only for `vX.Y.Z` production tags. Do
not submit alpha, beta or daily builds to WinGet.

## Signing

GitHub/winget artifacts use SignPath Foundation Authenticode signing and must be
timestamped and verified before release. Microsoft Store MSIX submissions follow
a separate path and are re-signed by Microsoft after certification. Unsigned
package-rehearsal artifacts are never eligible for winget submission.

The first manifest is submitted manually after both architecture packages have
been installed and verified. Later updates may be automated with a fine-grained
token or GitHub App limited to Orlin's winget fork; release workflows must not
receive broad access to the maintainer's other repositories.

