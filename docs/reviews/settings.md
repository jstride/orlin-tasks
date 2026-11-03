# settings screens — review

Accounts · Appearance · Notifications · About. Checked against `DESIGN.md` (M3,
dark-first, seed `#3D5A47`). `[P1]`/`[P2]`/`[P3]` as before.

> Resolved / great additions: Appearance now has **"Adjust calendar colours to
> theme" → "softened into the current Material 3 theme"** (this is the exact
> harmonisation the Lists review asked for), plus **Time zone / Time format**
> controls (the single source of truth for the clock-format inconsistency), and a
> proper 3-way System/Light/Dark theme control per spec.

---

## Cross-cutting (all four sub-pages)

- [x] **[P2]** Big empty band at the **top** of every settings page — content starts
  ~1/4 down, as if vertically centred. Settings are scrolling content lists; **top-
  anchor** them with a consistent top padding instead, so the page title sits up
  under the chrome.
- [x] **[P2]** Reconnect/account **text fields** are fully-rounded boxes with no
  active indicator — off-spec. M3 filled spec: fill `surfaceContainerHigh`, **top
  corners 4 / square bottom**, bottom indicator (`outline` rest, `primary` focus).
  Fix via the field theme (same fix as onboarding/account setup).
- [x] **[P3]** Heavy use of **segmented buttons** (periodic refresh, theme, time
  zone, time format, due-date fallback) but they aren't in `DESIGN.md`. Add a
  "segmented button" component entry (selected = `secondaryContainer` /
  `onSecondaryContainer` + check, rest transparent) so they're themed centrally —
  they already look consistent, just codify it.

---

## Accounts

- [ ] **[P2]** Stray **colour sliver bleeding in at the far-right edge** (mid-height,
  green/purple). Looks like the same render artifact as the earlier teal sliver —
  shouldn't be visible; track it down.
- [x] **[P2]** "**Remove account**" is a destructive action shown as a neutral text
  button. Per spec, destructive = `error` — render it in `error` red (and confirm
  before removing: "Remove account? …").
- [x] **[P3]** The account card shows both an "**Enabled**" text badge **and** the
  toggle — two encodings of one state. Drop the badge (the toggle already says it),
  or make the badge purely a passive status label.
- [x] **[P3]** When a password is entered, the **Reconnect** button should become the
  **Filled** primary (it's correctly disabled/tonal while empty).

## Appearance

- [x] **[P2]** Page subtitle "Choose how orlin follows your device theme" is too
  narrow — the page also covers date/time and colours. Broaden, e.g. "Theme, date &
  time, and list colours."
- [x] **[P2]** Make sure every date/time render across the app actually **reads from**
  the new Time format control — the Lists screen still showed 24h "15:00" while other
  screens implied 12h. The control exists now; wire all formatting through it.
- [x] **[P3]** The "Adjust calendar colours" card is a bare toggle row while Theme and
  Date/time are titled icon cards — fine, but give it a one-line consistent structure
  so the three cards read as a set.

## Notifications

- [x] **[P1]** "Permission and platform behaviour" copy leaks **dev detail**:
  "Production builds should use package identity for the most reliable toast
  behaviour." That's an engineering note, not user-facing (same class as the earlier
  "Flutter codebase" leak). Rewrite for users ("Reminders appear as Windows
  notifications.") or move it to developer docs.
- [x] **[P3]** "Due-date fallback" is clear; consider naming it "Default reminder time"
  for plainer voice. Optional.

## About

- [x] **[P1]** **Branding case.** The card title reads "**Orlin Tasks**" (title case)
  while the window chrome correctly says "orlin tasks". `DESIGN.md` branding is
  explicit: the product name is **orlin**, always lowercase. Fix to lowercase.
- [x] **[P3]** Add the "**orlin by sindorin**" attribution here per the branding
  section (sindorin smaller / lighter, never dominant) — About is the right home for
  it.
- [x] **[P3]** "Clear logs" is mildly destructive — keep it neutral/tonal (not primary
  emphasis); "View logs" is correctly the emphasised action.

---

## Quick wins
1. [x] Top-anchor all settings pages (kills the empty top band everywhere). *(P2)*
2. [x] Rewrite the Notifications dev-jargon line; lowercase "orlin" on About. *(P1)*
3. [x] Route all date/time through the new Time format setting. *(P2)*
4. [ ] Run down the right-edge colour-sliver artifact on Accounts. *(P2)*
