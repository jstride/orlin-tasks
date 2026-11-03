# lists screen — review

Checked against `DESIGN.md` (M3, dark-first, seed `#3D5A47`). Scope: Lists overview
+ list detail, and the new per-list (CalDAV) colours. `[P1]`/`[P2]`/`[P3]` as before.

---

## List colours — is honouring CalDAV colours a good idea?

**Yes — it's the right call, with guardrails.** The colour is real user data carried
on the CalDAV calendar (`CALENDAR-COLOR` / Apple calendar colour), so showing it is
*trustworthy* and *functional*, and it aids scannability. The risk is the
**Calm / low-stimulation** principle: raw server hexes can be neon and clash with the
dark M3 palette. Your current icons look sensibly **muted**, so you're most of the
way there. To keep it on-system:

- [x] **[P1]** **Harmonise** every incoming colour into the dark scheme before use —
  clamp chroma and pin lightness to a tone band (M3's "harmonize toward primary" /
  blend toward `surfaceTint`). A garish `#FF0000` should resolve to a muted dark-theme
  tint, never raw. This keeps 7 different server colours feeling like one family.
- [x] **[P1]** Use it as a **small accent only** — the leading list **icon tint** and a
  **colour dot**, never large fills, never text colour. Identity, not emphasis.
- [x] **[P2]** Define a **fallback** for calendars with no colour: cycle a seed-derived
  set (`tertiary`, `secondary`, `primaryContainer`). Don't leave them grey/identical.
- [x] **[P1]** **Resolve the doc conflict.** `DESIGN.md` currently *assigns* colours
  ("Work → `primaryContainer`", "Personal → `tertiary`"). That contradicts honouring
  the server colour. Pick the model — **honour CalDAV colour, harmonised, with the
  seed set as fallback** — and add a short **"list colour"** subsection to `DESIGN.md`
  (ingest → harmonise → where it may appear → fallback). Right now this behaviour
  isn't in the system at all.

## Should Today tasks use the list colour?

**Yes — as the trailing list dot, and nothing more.** This is exactly the home for it
from the Today review: replace the repeated "· Personal" text with the list's
harmonised **colour dot** in the trailing slot. Benefits: consistent identity across
Lists ↔ Today ↔ detail, and it removes text noise at the same time.

- [x] **[P1]** Keep list colour as **identity only**. It must **not** touch the
  checkbox or status — those stay **semantic** per spec (checkbox `outline` at rest,
  `primary` when checked, `error` border overdue; overdue date = `error`). List colour
  lives in the dot / leading icon, never the control.
- [x] **[P2]** Apply the same dot in the **detail pane's "List" field** and in the
  **filter chips** so the colour means the same thing everywhere.

---

## The Lists screen itself

### List rows
- [x] **[P2]** Drop the raw CalDAV **URL** from every row
  (`https://caldav.example.com/dav/user@…`). It's dev noise, truncates anyway, and
  breaks the Minimal / no-jargon voice. Show the **account** (e.g. "user@example.com")
  or just the colour + name; keep the URL for the list's settings/detail.
- [x] **[P3]** De-emphasise **zero counts** in list rows — mute or hide
  so they don't read as errors, same as zero counts elsewhere.
- [x] **[P3]** Confirm the count-badge colour logic is intentional: selected row uses a
  neutral badge, unselected use a green (`secondaryContainer`?) badge — make the rule
  explicit and consistent.

### Duplicate task list
- [x] **[P2]** "Tasks in Garden Club" at the bottom of the **left** column duplicates the
  **right** detail pane. Both panes show the same content. Drop the left "Tasks in <list>" section when the detail pane is
  showing it (or only show it on compact, where there's no detail pane).

### Detail pane / task row
- [x] **[P2]** Same row-format rules as Today: in a **list-scoped** view, drop the
  redundant list name; render "repeats" as a small **repeat icon**, not text.
- [ ] **[P1]** **Clock format is inconsistent app-wide.** This screen shows **24h**
  ("15:00") while earlier screens implied 12h. Pick one (ideally follow the OS locale)
  and apply everywhere.

### Copy / framing
- [x] **[P3]** "CalDAV lists" / "7 CalDAV task lists" leans technical. "Your lists" /
  "7 lists" fits the voice better; surface "CalDAV" in account/settings, not as the
  list-section label.
- [ ] **[P3]** Sanity-check counts across screens: the Lists badge and the Today screen may count different sets. Confirm whether
  each label covers due-today or all active tasks.

### Account accent
- [x] **[P3]** Give the account value ("user@example.com") the **`tertiary` teal**
  accent per the account-role mapping, consistent with the detail pane.

---

## Quick wins
1. [x] Harmonise incoming CalDAV colours (clamp), and add a "list colour" section to
   `DESIGN.md` resolving the assign-vs-honour conflict. *(P1)*
2. [x] Reuse the harmonised colour as the **Today trailing dot** — identity only, never the
   checkbox. *(P1)*
3. [x] Drop the raw CalDAV URLs from list rows. *(P2)*
4. [ ] One clock format app-wide. *(P1)*
