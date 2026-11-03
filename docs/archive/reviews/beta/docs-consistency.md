# repo docs consistency — review (dev branch)

Checks `TODO.MATERIAL.md`, `TODO.md`, `README.md`, `AGENTS.md` on
`the development branch` for conflicts with the refreshed `docs/DESIGN.md` +
`lib/app/theme/app_theme.dart`, and against Flutter / M3 best practice.
`[P1]`/`[P2]`/`[P3]` as before.

Resolution: addressed in this branch. `TODO.MATERIAL.md` has been archived as
`docs/archive/TODO.material-implementation-plan.md`; `TODO.md`, `README.md`,
`AGENTS.md` and `docs/ARCHITECTURE.md` now reflect the shipped multi-account,
notification-capable v1 scope.

> **Correction to `theme-code.md` (fonts).** `pubspec.yaml` bundles `assets/fonts/`
> and the README confirms fonts ship in the build, so the fonts **are** packaged —
> downgrade that item from P1 to **P2**: the only remaining risk is whether
> `GoogleFonts.config.allowRuntimeFetching = false` is set in `main()`. If it
> isn't, `google_fonts` still pings `fonts.gstatic.com` despite the local copy —
> which also violates `AGENTS.md` → "No unnecessary outbound network requests".
> Verified: `lib/main.dart` sets `GoogleFonts.config.allowRuntimeFetching =
> false;` before `runApp`.

---

## TODO.MATERIAL.md — stale, and conflicts with decisions now locked in

This file reads as a **pre-implementation plan**. The work it describes is now
marked complete under TODO.md → "V1 Design System Compliance", and two of its
instructions would *reverse* what `DESIGN.md` / `app_theme.dart` now mandate.

- [x] **[P1]** **"Material 3 Expressive"** (header, and "fits the 'Expressive'
  goal" in §3). `DESIGN.md` is explicitly **calm / minimal / low-stimulation —
  "nothing flashes, pulses, or demands attention"**, which is the opposite of M3
  *Expressive* (vibrant colour, emphasised motion). Drop "Expressive" — it's plain
  Material 3. Leaving it invites a future contributor to add exactly the motion the
  design forbids.
- [x] **[P1]** **`ThemeExtension` for semantic colours** (§1). `DESIGN.md` states
  outright: **"No `ThemeExtension` is required in v1"** — overdue → `error`,
  account → `tertiary`, selected → `secondaryContainer`, completed → `primary` all
  map to standard roles, and `app_theme.dart` correctly does exactly that. This
  task contradicts both the doc and the shipped theme; remove it.
- [x] **[P2]** **Dynamic colour** (§3, "optional"). Adopting `dynamic_color` would
  override the fixed `#3D5A47` brand seed — at odds with "one seed, deliberate
  restraint" and the curated dark scheme. Keep it out of v1, or note clearly that
  the brand seed always wins.
- [x] **[P2]** **Hard-coded px in the type table** (§0/§2): "Detail title (40px)",
  "Page title 34–38px", "heading 34 vs 36–40 responsive rule". The canonical scale
  is `displaySmall` 36 / `headlineMedium` 28, and the doc says **"do not rename or
  resize"**. These px callouts (from old mockups) conflict with the role-based
  scale — and with the `theme-code.md` note about title roles. Reference roles, not
  pixels.
- [x] **[P2]** **Recommended action: archive or delete.** The plan is done and now
  duplicated by TODO.md. Move it to `docs/archive/` (like the other completed
  checklists) or add a "Superseded by DESIGN.md + TODO.md → Design System
  Compliance" banner, so its stale "Expressive"/`ThemeExtension` guidance can't be
  actioned.

## TODO.md — internal contradictions to resolve in the refactor

- [x] **[P1]** **Items ticked `[x]` at the top are listed as open bugs at the
  bottom.** "V1 Design System Compliance" marks **"Filters → FilterChip with
  `secondaryContainer` selected state"** done, but the "Theme code" section below
  (and `theme-code.md`) lists the chipTheme as still wrong (filled rest, border on
  selected, low-contrast selected label). Same for **"Text fields → M3 filled"**
  (ticked) vs the onboarding/account screens still rendering rounded, indicator-less
  fields. Untick the ones that are theme-correct-but-not-applied, or split "themed"
  from "applied at all call sites".
- [x] **[P2]** **Light-mode AA is both done and not done.** Top: "[x] Verify the
  seed-generated light scheme passes WCAG AA". Bottom: "[ ] [P3] Verify the whole
  first run in light mode" + `theme-code.md` says contrast still unverified.
  Reconcile to one status.
- [x] **[P2]** **Stack rename.** TODO.md links the work to `DESIGN.md` and
  `app_theme.dart` cleanly (good) — just make sure the refactor doesn't pull the
  "Expressive" label back in from TODO.MATERIAL.md.
- [x] **[P3]** The six screen reviews + theme-code notes now living at the bottom of
  TODO.md duplicate the per-file reviews in `docs/reviews/`. On refactor, point
  TODO.md at `docs/reviews/` rather than holding two copies that can drift.

## README.md

- [x] **[P1]** **Scope is out of date.** README: *"Version 1 is intentionally
  small: **One required CalDAV account**"*. The app now ships **multi-account**
  (TODO.md → V1 Multi-Account Handling all `[x]`; Settings → Accounts list,
  switcher, per-account reconnect). The feature list also omits multi-account,
  on-device **notifications/reminders**, periodic refresh, and RRULE handling that
  are now in v1. Bring the README scope in line with what actually shipped.
- [x] **[P2]** **Broken doc link (case).** Confirmed the canonical file is
  **`AGENTS.md`** and kept the README link aligned with that case.
- [x] **[P3]** **Product name.** README now uses **orlin** as the displayed product
  name and points to `docs/DESIGN.md` for lowercase branding.
- [x] **[P3]** README says web/Linux/macOS targets "are intentionally not kept in
  this repository", but a **`web/`** directory exists at repo root. Remove it or
  update the sentence.
- [x] **[P3]** **Doc index disagrees with AGENTS.md** (see below) — align the two
  lists of canonical docs.

## AGENTS.md

Solid and well-aligned overall — the privacy/security/open-standards rules match
the product, and the **Design System** section correctly points to `docs/DESIGN.md`
with no "Expressive" language. Issues are staleness, not direction.

- [x] **[P1]** **"Explicitly Out of Scope" is wrong for the current v1.** It lists
  **Multiple accounts, Notifications, Push notifications, Recurring tasks,
  Background sync complexity** as *not* to be built — yet all are implemented and
  ticked in TODO.md, and `flutter_local_notifications` + multi-account code are in
  the repo. An agent reading this file as canonical would (correctly per the file)
  try to *remove* shipped features. Update "Current Version Scope" / "Out of Scope"
  to match reality.
- [x] **[P1]** **Storage model conflict.** "Single CalDAV account only / CalDAV
  account is required" contradicts the shipped multi-account handling. Reword to
  "one or more CalDAV accounts".
- [x] **[P2]** **Filename + self-reference.** The canonical file is `AGENTS.md`;
  the title, documentation list and README link now agree.
- [x] **[P2]** **Documentation index mismatch.** Confirmed `docs/PRODUCT.md` and
  `docs/CONSTRAINTS.md` do not exist. README and `AGENTS.md` now publish the same
  canonical documentation set, including `docs/DESIGN.md` and `docs/BUILD.md`.
- [x] **[P3]** **google_fonts vs the dependency policy.** AGENTS.md bans
  "unnecessary outbound network requests" and proprietary-cloud reliance. `google_fonts`
  default behaviour (runtime fetch from Google) sits awkwardly with that. Either add
  a one-line exception noting it's bundled + runtime-fetch-disabled, or it'll read as
  a policy violation on audit. (Ties to the fonts item up top.)

---

## Quick wins
1. Strip "Expressive" + the `ThemeExtension` task from TODO.MATERIAL.md, then
   archive the file. *(P1 — stops a future reversal of locked decisions)*
2. Update AGENTS.md scope + README scope to include multi-account & notifications.
   *(P1 — both docs currently describe a smaller app than what shipped)*
3. Confirm the canonical `AGENTS.md` case so the README link resolves. *(P2)*
4. Untick the "done" theme items that aren't applied at call sites. *(P1, TODO.md)*
5. Confirm `allowRuntimeFetching = false` for google_fonts. *(P2 — privacy)*
