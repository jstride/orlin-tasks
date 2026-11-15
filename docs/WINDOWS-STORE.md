# Microsoft Store distribution

Orlin Tasks uses an MSIX bundle for Microsoft Store distribution. The Store
package is built from the same MPL-2.0 source as the direct GitHub and WinGet
release, but it follows a separate signing path:

- GitHub and WinGet portable ZIPs contain the SignPath-signed executable.
- The Store workflow creates an unsigned MSIX bundle and retains it as the
  protected `store-windows-msixbundle` workflow artifact.
- Partner Center validates and Microsoft signs the Store package after
  certification. The unsigned bundle must not be offered as a public download.

## Reserved identity

The package manifest contains the exact values from Partner Center:

- Package identity name: `SindorinPtyLtd.orlintasks`
- Publisher: `CN=07E61984-67E2-4A2A-9A9D-E32162EA87DA`
- Publisher display name: `Sindorin Pty Ltd`
- Partner Center Product ID: `9NLSV7L538R2`
- Application ID: `OrlinTasks`

After Microsoft publishes the product, its stable Store detail URL will use the
Product ID: `https://apps.microsoft.com/detail/9NLSV7L538R2`. Do not advertise
that URL until the listing is available to its intended audience.

Do not replace the publisher with the SignPath Foundation certificate subject.
The Store signs this package independently.

## Version mapping

Microsoft Store package versions have four numeric components. The first must
be non-zero and the fourth is reserved for Store use and must be `0`. Orlin is
currently pre-1.0, so the package script maps semantic versions by adding one to
the major component:

| Orlin version | Store identity version |
| --- | --- |
| `0.1.0` | `1.1.0.0` |
| `0.2.3` | `1.2.3.0` |
| `1.0.0` | `2.0.0.0` |

This mapping is deterministic, monotonic and leaves the Store-managed revision
component untouched.

## Build output

For each release architecture, `package_windows_msix.ps1`:

1. copies the complete Flutter Windows release directory;
2. removes build-only symbol and linker files;
3. writes the reserved identity and architecture into `AppxManifest.xml`;
4. generates the required Store, app-list and tile assets from the 1024 px
   source icon;
5. packages the directory with the current Windows SDK `MakeAppx.exe`.

`bundle_windows_msix.ps1` then combines the x64 and ARM64 packages into one
unsigned `.msixbundle`. The package-rehearsal workflow exercises the same pack
and bundle path without requiring Partner Center credentials.

## Submission checklist

Before uploading the retained bundle to Partner Center:

1. Download `store-windows-msixbundle` from the protected release workflow.
2. Confirm the tag, commit and workflow approval are the intended release.
3. Run the Windows App Certification Kit against a locally test-signed copy.
4. Test install, launch, CalDAV networking, secure credential storage,
   notifications and notification activation on clean x64 and ARM64 devices.
5. Upload the original unsigned bundle to Partner Center.
6. Complete pricing, markets, listing, privacy, age rating and support details.
7. Use a private audience or package flight for the first certified build.
8. Verify purchase, install, update and uninstall before broad availability.

The package declares `runFullTrust` because Orlin is a packaged Flutter desktop
application. Any additional restricted capability requires an explicit product
decision and Store justification.
