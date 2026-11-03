## Today page — schedule sectioning + empty state

Purpose of Today = triage today's attention: **overdue** + **due today** only.
Undated tasks do not belong here (they live in Lists). Voice: plain, sentence
case, not cheerful (empty-state copy uses the light-but-plain "6b" tone).

### Sectioning
- [x] **[P1]** Remove the **"Anytime"** section from Today. Undated tasks appear
  in **Lists** only, never on Today.
- [x] **[P1]** Add an **"Overdue"** section ordered **above** "Today". Style
  overdue tasks with the `error` role — checkbox `error` border, due/time text in
  `error` (`#FFB4AB`).
- [x] **[P1]** Keep the **"Today"** section below Overdue.
- [x] **[P1]** Inclusion rule for the screen: a task shows if it is **overdue**,
  OR **due today**, OR **has a reminder today** (even with no due date).
  Everything else falls off Today.
  - Reminder-only tasks (no due date, reminder today) go in **Today**, with the
    reminder time as their metadata line.
  - Tie-break: a task that is both overdue **and** has a reminder today sorts
    into **Overdue**.
- [x] **[P2]** Pin the group-header type role and apply it to both "Overdue" and
  "Today": `titleMedium` (16/500, sentence case) **or** the `labelSmall` eyebrow
  (11/500, +0.5, uppercase). Pick one, use consistently.

### Empty state (nothing overdue and nothing due today)
- [x] **[P1]** Render one of two variants at runtime:
  - **6a — incomplete undated tasks exist:** headline **"Nothing due today.
    Enjoy it."** plus a nudge link (see below).
  - **6b — no incomplete undated tasks:** headline **"Nothing due today. Enjoy
    it."** with **no** nudge.
- [x] **[P1]** Nudge link (6a only): a low-emphasis **text button** in `primary`
  reading **"Browse your lists"** (or "Pick something from your lists") that
  navigates to the **Lists** tab. Only render it when incomplete undated tasks
  exist — otherwise there's nothing to browse to.
- [x] **[P2]** Follow the DS empty-state rules: sentence case, no emoji, an
  invitation to act — not an error or an apology.
- [ ] **[P3]** Optional: point the nudge at a filtered "no date" view in Lists
  rather than the top of Lists, so the user lands directly on the undated tasks.
