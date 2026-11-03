# lib/app/theme — code review (dev branch)

Review of `lib/app/theme/app_theme.dart` + `theme_mode_controller.dart` on
`the development branch`, against `docs/DESIGN.md` (canonical) and Flutter / M3
best practice. `[P1]` ship-blocker, `[P2]` should-fix, `[P3]` polish.

> **Faithful already** — dark `ColorScheme` matches the curated roles exactly;
> light is `fromSeed` (not hand-pinned, as the doc requires); the M3 type scale,
> shape (`OrlinRadii`), spacing, and motion (`OrlinMotion`) tokens all match; the
> **text-field theme is correct** (filled `surfaceContainerHigh`, top-4/square-
> bottom, `outline`→`primary` indicator); `theme_mode_controller` is clean
> (`AsyncNotifier`, sqlite persistence, `ThemeMode.system` default). Modern APIs
> throughout (`WidgetStateProperty`, `withValues`, the `…ThemeData` classes).

---

## Honouring the design update

### [P1] google_fonts fetches Roboto/Roboto Flex at runtime — wrong for a privacy-first, offline app
`GoogleFonts.robotoFlex()` / `.roboto()` download from `fonts.gstatic.com` on
first use unless the files are bundled. That contradicts the product's core
promise ("your data stays on your server") and the doc's own claim of
**"no first-frame fallback"** — as written there *is* a network round-trip and a
fallback flash, and the app makes an outbound request to Google on launch.
- [x] Bundle the two families as assets and disable runtime fetching:
  `GoogleFonts.config.allowRuntimeFetching = false;` in `main()` + add the `.ttf`
  files under `assets/fonts` (or drop `google_fonts` and wire them via
  `fontFamily`/`pubspec`). Verify no request to `gstatic.com` at launch.

### [P2] chipTheme doesn't match the doc (the filter-pill bug seen on Today/Lists)
Doc: **rest = transparent + `outline` border + `onSurfaceVariant`; selected =
`secondaryContainer`, _no border_**. Code sets `backgroundColor:
surfaceContainerLow` (filled, not transparent) and a **constant** `side: outline`
(so selected chips keep a border).
- [x] `backgroundColor: Colors.transparent` (or `surfaceContainerLowest`/none).
- [x] Resolve the side by state — `BorderSide.none` when
  `WidgetState.selected`, else `BorderSide(color: cs.outline)`.
  Done for the Today/Lists filter-chip call site; this Flutter SDK's
  `ChipThemeData.side` is still a single `BorderSide?`, so the global theme
  cannot express selected vs unselected borders on its own.

### [P2] bottom sheet uses the wrong surface tier
Doc maps **`surfaceContainerLowest`** to the bottom-sheet background; code uses
`surfaceContainerLow`.
- [x] `bottomSheetTheme.backgroundColor: cs.surfaceContainerLowest`.

### [P2] NavigationBar doesn't recolour label/icon by selection
`navigationRailTheme` handles selected/unselected label colours, but
`navigationBarTheme` sets a single constant `labelTextStyle` and no icon-state
colours. Doc: **active label/icon `onSecondaryContainer`, inactive
`onSurfaceVariant`** (and active icon is the *filled* Rounded variant).
- [x] Resolve `labelTextStyle` and add `iconTheme` via `WidgetStateProperty`
  (`onSecondaryContainer` selected / `onSurfaceVariant` not), mirroring the rail.

### [P3] title roles use Roboto, not Roboto Flex
Doc: Roboto Flex for **display / headline / title**; Roboto for body/label.
`titleMedium`/`titleSmall` are built with `_roboto`. (`titleLarge` is correctly
`_flex`.)
- [x] Move `titleMedium`/`titleSmall` to `_flex`, **or** amend the doc to say
  "title*Large* in Roboto Flex; the denser title roles in Roboto" — then make
  code and doc agree (doc is canonical).

### [P3] switch off-track colour vs doc
Code off-track = `surfaceContainerHighest` (the real M3 default); doc's
parenthetical says `secondaryContainer`. Code is arguably more M3-correct here.
- [x] Reconcile — update the doc parenthetical to `surfaceContainerHighest`, or
  change the code if the doc value is intentional.

### Note — text fields are themed correctly here
The rounded, indicator-less fields seen on onboarding/account-setup/settings are
**not** coming from this theme — those screens are using un-themed
`TextField`/`InputDecoration`. Fix at the call sites (or pass
`Theme.of(context).inputDecorationTheme`), not here.

---

## Flutter / M3 best practice

### [P2] no appBarTheme — kills the "calm" intent on scroll
With no `appBarTheme`, M3 applies a **surface-tint overlay when content scrolls
under the app bar** — a moving colour shift that fights the "nothing pulses /
no custom elevation in dark mode" principle.
- [x] Add `appBarTheme: AppBarTheme(backgroundColor: cs.surface,
  scrolledUnderElevation: 0, surfaceTintColor: Colors.transparent,
  titleTextStyle: text.titleLarge, centerTitle: false)`.

### [P3] snackBar / tooltip unthemed
Sync messages ("Synced.", "Sync failed…") use the default M3 SnackBar
(`inverseSurface` — a light bar in dark mode) which can read as alarming for a
calm, routine confirmation.
- [x] Add a `snackBarTheme` (e.g. `surfaceContainerHigh` bg, `onSurface` text,
  `behavior: floating`, medium shape) so confirmations stay quiet.

### [P3] overdue checkbox state can't live in the theme — confirm it's at the call site
Doc requires an **`error` border when overdue**; `checkboxTheme` only encodes
rest/checked. That's expected (it's per-task state), but make sure the task-item
widget actually applies `side: BorderSide(color: cs.error)` when overdue —
otherwise the rule is documented but never rendered.
- [x] Confirmed in `_TaskListItem`: overdue tasks pass `colorScheme.error` to the
  checkbox `side`.

### [P3] splashFactory
`InkRipple` is a deliberate calmer choice over M3's `InkSparkle` — fine, just
confirm it's intentional and consistent across platforms.
- [x] Confirmed: `OrlinTheme` sets `splashFactory: InkRipple.splashFactory`
  globally.

### [P3] light-mode contrast still needs verifying
Doc asks to confirm `onSurface` / `onSurfaceVariant` / `error` pass WCAG AA in
the generated light scheme. Nothing in code guarantees it.
- [x] Run a contrast check on the light `ColorScheme` and adjust only if a role
  fails (prefer doc-level fix over per-widget overrides).

### [P3] guard against a theme-mode flash on cold start
`themeModeControllerProvider` is async; ensure `MaterialApp` reads the resolved
async value or falls back to `ThemeMode.system` while sqlite resolves. The app
must respect the OS theme on first run, then respect any stored app preference
once loaded.
- [x] `OrlinApp` uses `.value ?? ThemeMode.system`; the Windows white/black
  startup artifact is handled in the native runner sizing path, not by forcing
  a dark Flutter theme.

---

## Suggested order
1. Bundle fonts / disable runtime fetching. *(P1 — privacy + offline + flash)*
2. chipTheme transparent rest + state-resolved border. *(P2 — fixes the pills)*
3. bottom-sheet surface tier; NavigationBar state colours; appBarTheme. *(P2)*
4. Reconcile title-font + switch-track doc/code mismatches. *(P3)*
5. snackBar theme, light-mode AA check, theme-flash guard. *(P3)*
