# Versioning

orlin tasks uses the Flutter version field in `pubspec.yaml`:

```yaml
version: 0.1.0+1
```

The part before `+` is the user-visible version name. The part after `+` is the
build number.

Settings → About reads the version from the installed build at runtime
(`AppVersionSource`), so it always matches what was built, including a release
workflow's `--build-number`. Never copy the version into Dart code.

## Version Names

Use semantic versioning for production releases:

- `MAJOR` for incompatible product or data changes.
- `MINOR` for user-visible features that remain compatible.
- `PATCH` for fixes and small improvements.

While version 1 is not stable, use `0.x.y` versions. The first stable release
should be `1.0.0`.

## Build Numbers

Build numbers must increase for promoted release builds. Tagged automation uses
the GitHub run number as Flutter's `--build-number`; the value in `pubspec.yaml`
remains the local/default build number. Never rerun an already uploaded Apple or
Google build with a reused build number: create a new workflow run or increment
the source version.

Examples:

- `0.1.0+42`
- `0.2.0+87`
- `1.0.0+120`

## Prerelease Channels

Use Git tags and GitHub prereleases for non-production channels:

- `alpha/0.2.0` for Windows and Android test downloads on GitHub
- `beta/0.2.0+60`
- `v0.2.0` for production

Daily builds can use generated artifact names that include the date, commit SHA
and GitHub run number. They do not need production-style tags.

## Release Notes

Release notes should describe user-visible changes, sync/storage changes and
known issues. Security-sensitive fixes should be described clearly without
exposing exploit details.

## Version Updates

When preparing a production release:

1. Update `pubspec.yaml`.
2. Update release notes.
3. Run analyze, tests and release builds.
4. Tag the release as `vX.Y.Z`.
5. Approve the protected production environment after reviewing the exact commit.
6. Verify store uploads, signed artifacts, checksums and provenance.
7. Publish or promote the store releases after their test tracks pass.

