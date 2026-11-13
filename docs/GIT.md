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

- `daily` builds are scheduled from `main` and do not need tags.
- `alpha/<version>` for alpha prereleases.
- `beta/<version>` for beta prereleases.
- `vX.Y.Z` for production releases.

Production tags must match `pubspec.yaml` version names.

Tag workflows build from the tagged commit. `alpha` is intended for internal
validation; `beta` and `prod` GitHub environments require human approval before
signing or publishing. Release tags are never created by the workflow itself.

## Protected History

Protect `main` and production release branches. Do not force-push shared branches
unless everyone working on the branch has agreed.

Release tags should be immutable. If a release build is wrong, create a new patch
version rather than moving an existing production tag.

Pull-request workflows have read-only repository access and receive no signing
credentials. Do not add release secrets to plaintext variables, workflow files,
local credential examples or issue comments.
