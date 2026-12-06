# Git Workflow

This workflow keeps release history understandable and supports daily, alpha,
beta and production build channels.

## Branches

- `main`: stable integration branch. It should always pass analyze and tests.
- `feature/<short-name>`: focused feature or fix work.
- `release/<version>`: optional hardening branch for beta and production
  candidates.
- `hotfix/<short-name>`: urgent production fixes.

Avoid long-lived feature branches. Rebase or merge from `main` regularly enough
to keep conflicts small.

## Commits

Make small, logical commits. A commit should normally represent one reviewable
idea, such as a UI change, repository change, test addition or documentation
update.

Commit messages should use a short imperative subject:

```text
Document Windows release build
Fix account sync lookup for task completion
```

Do not mix unrelated refactors with behavioural changes.

## Pull Request Flow

1. Branch from `main`.
2. Make focused commits.
3. Run `flutter analyze` and `flutter test`.
4. Update documentation when needed.
5. Open a pull request into `main`.
6. Squash only when it improves history; otherwise preserve useful logical
   commits.

## TODO Work Items

Use `TODO.md` as the high-level workboard. Put detailed implementation
checklists in `TODO/` when a feature, fix or audit needs its own working notes.

- Create one Markdown file per focused chunk of work, for example
  `TODO/DESIGN-COMPLIANCE.md`.
- Keep TODO files scoped to work that is planned, in progress or under review.
- Update the relevant TODO file as part of the same branch that implements the
  work.
- When the work is complete and merged, move the TODO file to `TODO/archive/`.
  If the checklist has lasting architectural or release value, also summarize
  the outcome in the appropriate document under `docs/`.

## Tags

Use tags to drive release channels:

- `dev` tracks the latest developer prerelease published from `main`. Scheduled
  and manually dispatched packaging runs produce Actions artifacts.
- `alpha/<version>` for alpha prereleases.
- `beta/<version>` for beta prereleases.
- `vX.Y.Z` for production releases.

Alpha, beta and production release tags must match the version before `+` in
`pubspec.yaml`. The release workflow uses the tagged commit and the GitHub
Actions run number.

### Publish a test build

Use `alpha/<version>` to publish Windows portable ZIPs and a signed Android APK
to [GitHub Releases](https://github.com/jstride/orlin-tasks/releases). After the
workflow is on `main`, CI passes and the [alpha signing environment](BUILD.md#alpha-signing-setup)
is ready, tag the reviewed commit. For `version: 0.1.0+1`, run the following.

```powershell
git switch main
git pull --ff-only
git tag -a alpha/0.1.0 -m "orlin tasks 0.1.0 alpha"
git push origin refs/tags/alpha/0.1.0
```

Approve the Android signing job in the Release run. After the builds succeed,
download the APK, the Windows ZIP for your architecture, and `SHA256SUMS` from the
prerelease's **Assets** section.

## Protected History

Protect `main` and production release branches. Do not force-push shared branches
unless everyone working on the branch has agreed.

Keep alpha, beta and production tags immutable. If a release build is wrong,
create a new patch version. The rolling developer prerelease is the sole
exception and updates the `dev` tag after its new downloads are uploaded.

Pull-request workflows have read-only repository access and receive no signing
credentials. Do not add release secrets to plaintext variables, workflow files,
local credential examples or issue comments.
