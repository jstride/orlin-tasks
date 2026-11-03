# first-run account setup — review

Checked against `DESIGN.md` (M3, dark-first, seed `#3D5A47`). Scope: the
"Connect your account" step. `[P1]` blocks a clean first run, `[P2]` polish.

> Resolved since the last pass: back arrow is present, the duplicate "Accounts"
> heading and settings eyebrow are gone (now framed as "Connect your account"),
> and the stray teal vertical sliver is no longer showing. 

## Vertical placement (narrow / tall windows)
- [x] **[P1]** Content sits slightly low on the narrow window. The header + card
  group is **true-centered** vertically; on a tall window that leaves a big gap
  above and below, and because the screen has no top-anchored element, the optical
  centre reads low. Fix one of:
  - **Top-anchor instead of centre** on tall/narrow: pin the content with a
    responsive top offset (≈ 12–16% of height, clamped to ~96–160px) and let the
    page **scroll** — forms feel grounded top-anchored and never float. *(Preferred —
    also matches the splash fix.)*
  - Or bias the centre **upward**, e.g. `Align(Alignment(0, -0.25))`, so the group
    lands near optical centre rather than geometric centre.
  - Keep pure centring only when the window is short enough that it doesn't open a
    large gap (i.e. switch to centred below some height threshold).
- [x] **[P2]** Wrap the content in a scroll view so a short window never clips the
  Connect button (a fixed-height centre would cut it off).
- [x] **[P2]** Cap the card width on narrow. It runs nearly edge-to-edge (~30px
  margins); constrain to ~520px with 24px side padding so it doesn't sprawl.

## Text fields (off-spec)
- [x] **[P2]** Fields don't match the M3 filled spec. `DESIGN.md`: fill
  `surfaceContainerHigh`, **top corners 4 / square bottom**, with a bottom active
  indicator (`outline` at rest, `primary` on focus). Current fields are
  fully-rounded boxes with no underline indicator — restandardise via the field
  theme (`inputDecorationTheme` already matches, so these are widgets not using the
  themed decoration).

## Connect button
- [x] **[P2]** Same as the splash CTA: should be **Filled** — bg `primary
  #9FD3AD`, label + link icon `onPrimary #07391E`, full stadium, 40h. The current
  pill is tonal/low-contrast; unify both CTAs on one themed Filled button.

## Minor
- [x] **[P3]** Card radius looks large (~16–20). `DESIGN.md` cards are **medium
  (12)**; standardise via `cardTheme`. (The inner link-icon tile is correct —
  medium 12, `primaryContainer #245132`, icon `onPrimaryContainer`.)
- [x] **[P3]** Define Connect states: loading ("Connecting…"), success, and a
  failure message per the voice guide ("Sync failed. Check your server
  connection.").
