# first-run splash — review

Checked against `DESIGN.md` (M3, dark-first, seed `#3D5A47`). Scope: the
onboarding/splash screen only. `[P1]` blocks a clean first run, `[P2]` polish,
`[P3]` nice-to-have.

## Copy
- [x] **[P1]** Typo in the tagline: "**You** tasks, synced" → "**Your** tasks,
  synced." (hero, highest-visibility line).
- [x] **[P2]** CTA wording: `DESIGN.md`'s canonical onboarding CTA is "Add a
  CalDAV server to get started." Either adopt it, or keep "Connect your account"
  and update the voice guide so the two don't drift.
- [x] **[P3]** Use recognisable CalDAV examples in the sub-caption, such as "Works with
  Fastmail, Nextcloud, iCloud and any CalDAV server."

## Brand lockup (icon + wordmark)
- [x] **[P2]** Wordmark weight is wrong. `orlin-wordmark.svg` specifies **Roboto
  Flex, weight 800, letter-spacing ≈ -2.5**; the splash renders a light/regular
  weight, so it reads thin and generic. Set the heavy weight + tight tracking.
- [x] **[P3]** Tighten the gap between the mark and the wordmark so they read as
  one lockup (currently a touch loose).

## CTA button
- [x] **[P2]** Should be a **Filled** button per the button table: bg `primary
  #9FD3AD`, label/icon `onPrimary #07391E`, full (stadium), 40h. The current pill
  looks tonal/desaturated with muted grey-green label — verify it's the Filled
  variant and that the label passes AA on the green fill.

## Layout / responsive
- [x] **[P1]** Mid/narrow widths break. Below the two-pane breakpoint the
  illustration pane is clipped on the right and content is cut off at the bottom,
  with dead space in between. Define the rule: **≥840px** two-pane (content left,
  illustration right); **below**, single scrollable column with the illustration
  either hidden or shown as a compact top banner. Mirrors the nav breakpoints in
  `DESIGN.md`.
- [x] **[P2]** Vertical balance: the left content column is top-aligned while the
  right illustration card is centered, so the screen feels lopsided. Center the
  content column vertically (or top-align both) and apply the spec screen padding
  (24 horizontal / 48 top).

## Illustration
- [x] **[P3]** Confirm the centre mark is **static**. `DESIGN.md` motion is
  explicit — "nothing flashes, pulses, or demands attention" — so no pulsing halo
  or animated radar sweep on a calm first screen.

---

### Icon / wordmark: image file or drawn in app?

**Draw both in-app — don't ship them as bitmaps here.**

- **Mark** (the two concentric rings): it's just two circles — outer ring
  `#38493D` 18-wide, inner ring `#9FD3AD` — so paint it with `CustomPaint` (or two
  nested decorated boxes). Drawing it keeps it crisp at any DPI, lets it recolour
  from the theme, and needs no asset load. If you keep the rounded-square tile
  behind it, draw that too (rounded rect, `#171D19`).
- **Wordmark "orlin"**: render as **live text** in Roboto Flex 800 (tracking
  ≈ -2.5, `onSurface #EDEFEA`) — `orlin-wordmark.svg` is itself a `<text>` element,
  confirming it's meant to be type, not artwork. This also fixes the thin-weight
  issue above.
- **The only place a raster icon belongs** is the OS launcher / app icon —
  Android mipmaps, iOS `AppIcon.appiconset`, the web favicon, the desktop window
  icon. That's what `orlin-icon.png` is for; it should never appear inside a
  screen.
