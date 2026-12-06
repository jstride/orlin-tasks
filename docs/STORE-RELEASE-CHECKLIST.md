# Store and Release Checklist

This is the source of truth for work that cannot be completed by the build
itself. `[Maintainer]` tasks require an account, legal decision, physical device or
human approval. `[Automation]` tasks are enforced by the repository workflows.
Never paste a secret, certificate or recovery code into this file or an issue.

## Release blockers

- [ ] **[Maintainer] Audit the complete Git history before making the repository
      public.** Use GitHub secret scanning plus an independent history scanner;
      remove exposed material from history and rotate it before changing
      visibility.
- [x] **[Maintainer] Use MPL-2.0 for source and official paid store builds.** Preserve
      recipients' access to the corresponding tagged source and do not use a
      proprietary commercial dual licence. Confirm ownership of all existing
      contributions before accepting outside contributions.
- [x] **[Maintainer] Confirm the legal publisher name:** `Sindorin Pty Ltd`.
- [ ] **[Maintainer] Record the remaining publisher details:** D-U-N-S number,
      registered address, domain email, public website, support address and the
      person authorised to accept store terms.
- [ ] **[Maintainer] Publish a full privacy policy at a stable HTTPS URL.** Reconcile
      it with the short in-app policy. It must cover local SQLite data, OS secure
      credential storage, user-selected CalDAV servers, notifications, local
      logs, retention/deletion, children, changes and a contact address.
- [ ] **[Maintainer] Configure protected `alpha`, `beta` and `prod` GitHub
      environments.** Require reviewer approval in all three environments.
      Restrict production tags and environment secrets to maintainers with MFA.
- [ ] **[Automation]** CI must pass without changing `pubspec.lock`; production
      tags must match the version name in `pubspec.yaml`.

## GitHub repository and releases

- [ ] **[Maintainer]** Make the repository public only after the history audit and
      licence decision.
- [ ] **[Maintainer]** Enable private vulnerability reporting, secret scanning,
      Dependabot alerts and branch protection for `main`.
- [ ] **[Maintainer]** Require the `Analyze and test` check before merge and prevent
      force pushes or deletion of `main`.
- [ ] **[Maintainer]** Keep alpha, beta and production tags immutable. Correct a
      bad release with a new version. Allow the rolling `dev` tag to move.
- [ ] **[Automation]** Run the package rehearsal for Android, Windows x64/ARM64,
      macOS ARM64/Intel and unsigned iOS on updates to `main`, weekly and on demand.
- [ ] **[Automation]** Attach signed Android packages, SignPath-signed Windows
      portable bundles, notarized macOS DMGs, checksums and build provenance to
      tagged GitHub Releases.
- [ ] **[Maintainer]** Install an early alpha from each published artifact on clean
      physical devices before enabling production publication.

## Android signing and Google Play

- [ ] **[Maintainer]** Create the Play Console organization account for Sindorin and
      complete identity verification.
- [ ] **[Maintainer]** Reserve `com.sindorin.orlin.tasks`. Do not create another
      application ID for release channels.
- [ ] **[Maintainer]** Generate a dedicated Android upload keystore; keep two encrypted
      offline backups and record its alias and recovery owner.
- [ ] **[Maintainer]** Enrol in Google Play App Signing. Retain the upload key; let Play
      hold the app-signing key.
- [ ] **[Maintainer]** Add these protected environment secrets:
  - `ANDROID_KEYSTORE_BASE64`
  - `ANDROID_KEY_ALIAS`
  - `ANDROID_KEY_PASSWORD`
  - `ANDROID_STORE_PASSWORD`
- [ ] **[Maintainer]** Create an App Store service account with access only to Orlin and
      add its JSON credential only when Play upload automation is implemented.
- [ ] **[Maintainer]** Complete Data Safety truthfully: Sindorin has no analytics or ad
      collection; the app sends task/account traffic only to servers configured
      by the user. Re-check every dependency before answering.
- [ ] **[Maintainer]** Supply the Play icon, feature graphic, phone/tablet screenshots,
      short/full description, privacy URL, support URL, category, content rating
      and release notes.
- [ ] **[Maintainer]** Promote through internal testing, closed testing and production;
      test install and upgrade from each track.
- [ ] **[Automation]** Verify every APK signature and build the AAB and split APKs
      from the same tag and build number.

## F-Droid and Obtainium

- [ ] **[Maintainer]** Finish the public-source and licence blockers above.
- [ ] **[Maintainer]** Audit the dependency graph for F-Droid anti-features and confirm
      there are no proprietary build/runtime dependencies.
- [ ] **[Maintainer]** Add F-Droid/fastlane metadata, screenshots, changelogs and source
      tarball instructions after the first public tag.
- [ ] **[Maintainer]** Submit metadata to `fdroiddata` and respond to reproducibility
      review.
- [ ] **[Maintainer]** Document that an F-Droid-signed installation may require an
      uninstall before switching to the GitHub/Play signing lineage.
- [ ] **[Maintainer]** Test Obtainium against the GitHub Release APK naming pattern and
      publish the repository URL as the Obtainium source.

## Apple account and common setup

- [ ] **[Maintainer]** Enrol the Sindorin legal entity in the Apple Developer Program.
      Organization enrolment requires the legal entity, D-U-N-S record, domain
      email, public website and binding authority.
- [ ] **[Maintainer]** Register `com.sindorin.orlin.tasks` and create its App Store
      Connect records for iOS and macOS.
- [ ] **[Maintainer]** Create a least-privilege App Store Connect API key and record its
      issuer ID and key ID. The private key is downloadable once; back it up
      offline.
- [ ] **[Maintainer]** Add these protected variables:
  - `APPLE_TEAM_ID`
  - `APPLE_API_KEY_ID`
  - `APPLE_API_ISSUER_ID`
  - `APPLE_DEVELOPER_ID_APPLICATION` (full certificate identity)
- [ ] **[Maintainer]** Add these protected secrets:
  - `APPLE_API_PRIVATE_KEY`
  - `APPLE_DISTRIBUTION_P12_BASE64`
  - `APPLE_DISTRIBUTION_P12_PASSWORD`
  - `APPLE_IOS_PROFILE_BASE64`
  - `APPLE_DEVELOPER_ID_P12_BASE64`
  - `APPLE_DEVELOPER_ID_P12_PASSWORD`
- [ ] **[Maintainer]** Record certificate/profile expiry dates and rehearse revocation,
      replacement and API-key rotation.

## iOS App Store

- [ ] **[Maintainer]** Create the App Store distribution profile for the existing
      bundle ID and export it to `APPLE_IOS_PROFILE_BASE64`.
- [ ] **[Maintainer]** Complete App Privacy, age rating, export compliance, category,
      review contact and review notes.
- [ ] **[Maintainer]** Supply iPhone and iPad screenshots for every required display
      class, the 1024 px no-alpha icon, description, keywords, support URL and
      privacy URL.
- [ ] **[Automation]** Build the signed IPA and upload it to App Store Connect;
      never publish it as a general GitHub download.
- [ ] **[Maintainer]** Test the uploaded build through TestFlight on at least one
      current iPhone and one iPad, then manually select it for App Review.

## macOS direct and Mac App Store

- [ ] **[Maintainer]** Create/export a Developer ID Application certificate for direct
      distribution.
- [ ] **[Automation]** Build separate ARM64 and Intel apps, sign nested code,
      enable hardened runtime, create DMGs, notarize, staple and validate them.
- [ ] **[Maintainer]** Test both DMGs on clean Macs with Gatekeeper enabled, including
      Keychain access, notifications, CalDAV sync, update/reinstall and removal.
- [ ] **[Maintainer]** Create the Mac App Store distribution profile and confirm the
      sandbox, network-client and Keychain entitlements with App Review.
- [ ] **[Maintainer]** Add a universal Mac App Store archive/upload job after the first
      direct ARM64 and Intel builds prove every native plugin has both slices.
- [ ] **[Maintainer]** Retire Intel only after published usage evidence and the pinned
      Flutter release no longer supports it; record the final compatible Orlin
      version in release notes.

## Windows Store and direct signing

- [x] **[Maintainer]** Use a Microsoft Partner Center **Company** account for
      `Sindorin Pty Ltd`. Microsoft does not support converting an Individual
      account to Company later.
- [x] **[Maintainer]** Create the Microsoft Partner Center Company account and reserve
      the orlin tasks product name (reserved lowercase, exactly as shown in Partner Center). Store developer registration currently has
      no registration fee. Follow Microsoft's
      [developer-account guidance](https://learn.microsoft.com/windows/apps/publish/partner-center/partner-center-developer-account).
- [x] **[Maintainer]** Record the exact Store package values:
  - Identity name: `SindorinPtyLtd.orlintasks`
  - Publisher ID: `CN=07E61984-67E2-4A2A-9A9D-E32162EA87DA`
  - Publisher display name: `Sindorin Pty Ltd`
- [x] **[Maintainer]** Record Partner Center Product ID `9NLSV7L538R2` in the release
      records. It is not required in `AppxManifest.xml`.
- [x] **[Automation]** Generate the Microsoft Store logo set, x64/ARM64 MSIX
      packages and combined bundle using the reserved identity.
- [ ] **[Maintainer]** Apply to SignPath Foundation after the public repository and an
      initial release exist. Accept that SignPath Foundation is the certificate
      publisher for its free OSS signing programme and confirm the project still
      meets the [Foundation conditions](https://signpath.org/terms).
- [x] **[Automation]** Publish a code signing policy describing roles, privacy,
      origin verification and the exact project-owned executable that is signed.
- [ ] **[Maintainer]** Configure the SignPath artifact rule to Authenticode-sign
      `orlin_tasks.exe` inside the uploaded bundle without re-signing Flutter or
      third-party DLLs.
- [ ] **[Maintainer]** Add `SIGNPATH_API_TOKEN` as a secret and these variables:
  - `SIGNPATH_ORGANIZATION_ID`
  - `SIGNPATH_PROJECT_SLUG`
  - `SIGNPATH_SIGNING_POLICY_SLUG`
  - `SIGNPATH_ARTIFACT_CONFIGURATION_SLUG`
- [ ] **[Automation]** Refuse a Windows production release unless SignPath
      returns valid, timestamped signatures.
- [ ] **[Maintainer]** Submit the combined x64 and ARM64 MSIX bundle to Microsoft
      Store; Store MSIX submissions are re-signed by Microsoft and do not need
      the SignPath certificate.
- [ ] **[Maintainer]** Test Store install/update/uninstall and native notification
      activation separately on x64 and Windows-on-ARM hardware.

## winget

- [ ] **[Maintainer]** Complete the first trusted GitHub or Microsoft Store release
      before creating a manifest.
- [x] **[Maintainer]** Use the stable package identifier `Sindorin.OrlinTasks` and the
      publisher text `Sindorin Pty Ltd`; the executable CompanyName uses the
      same legal publisher name.
- [x] **[Automation]** Generate one manifest version containing x64 and ARM64
      portable ZIP entries, GitHub Release URLs and SHA-256 hashes.
- [ ] **[Maintainer]** Add `WINDOWS_PUBLISHER_NAME=Sindorin Pty Ltd` to the protected
      `prod` environment. Optionally override the planned `Sindorin.OrlinTasks`
      identifier with `WINGET_PACKAGE_ID` before the first public release.
- [ ] **[Maintainer]** Validate locally with the current winget tooling and submit the
      first `microsoft/winget-pkgs` pull request manually.
- [ ] **[Maintainer]** After the first manifest is accepted, add a fine-grained token or
      GitHub App that can update only the Orlin winget fork and automate later
      update pull requests.

## Per-release approval

- [ ] **[Maintainer]** Update `pubspec.yaml`, release notes and user-visible privacy or
      sync disclosures.
- [ ] **[Maintainer]** Run the package rehearsal and complete physical-device smoke
      tests before tagging.
- [ ] **[Maintainer]** Create an immutable alpha, beta or production tag.
- [ ] **[Maintainer]** Review the exact commit, checks and artifact provenance before
      approving the protected environment.
- [ ] **[Maintainer]** Approve the SignPath request and verify its signer/timestamp.
- [ ] **[Maintainer]** Review TestFlight, Play internal-track and Store certification
      results before production promotion.
- [ ] **[Maintainer]** Download the public artifacts, verify `SHA256SUMS`, install them
      as a user would and record the release evidence.

