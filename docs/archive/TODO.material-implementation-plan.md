# orlin — Material 3 theming implementation plan

Archived: this pre-implementation checklist has been superseded by
`docs/DESIGN.md`, `lib/app/theme/app_theme.dart` and the completed design-system
items in `TODO.md`.

Current design decisions:

- Use plain Material 3 with a calm, minimal, low-stimulation interface.
- Keep the fixed brand seed `#3D5A47`; do not add dynamic colour in v1.
- Map semantic colours to standard M3 roles:
  - overdue -> `error`
  - account -> `tertiary`
  - selected -> `secondaryContainer`
  - completed -> `primary`
- Do not add a `ThemeExtension` for v1 semantic colours.
- Use the canonical M3 type roles from `docs/DESIGN.md`; do not size headings
  from old mockup pixel callouts.

Historical note: the original checklist helped guide the adaptive layout,
theme foundation, M3 component pass and light/dark/system work. It is kept here
only as project history, not as active implementation guidance.
