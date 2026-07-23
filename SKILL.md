---
name: reminders-cli
description: Query and mutate Apple Reminders from the terminal via the `reminders` CLI. Use when an agent needs to read, create, complete, edit, delete, or search macOS reminders, or manage due dates, recurrence, priorities, and location alarms. Covers the JSON output contract, stable error codes, and the short-ID model.
---

# reminders-cli

Fast, minimal CLI for Apple Reminders (single Swift binary, public EventKit API only).
Binary: `reminders`. Grammar: `reminders <verb> ...` (like `gh`, `linear`, `jira`).

## Setup check

```sh
command -v reminders || echo "not installed: brew/build from https://github.com/steventsao/reminders-cli"
reminders lists
```

If a command fails with `access_denied`, the host app (terminal/agent runner) lacks
Reminders permission — direct the human to System Settings > Privacy & Security > Reminders.
Do not retry in a loop; permission requires a human click.

## Output contract

- Default output is human text **even when piped**. Always pass `--json` (or set
  `REMINDERS_JSON=1` once per session) when consuming output programmatically.
- Full machine-readable contract: `reminders schema` (commands, fields, error codes).
- Errors: JSON mode emits `{"error": {"code", "message", "detail?}}` on **stderr**;
  stdout stays empty on failure. Branch on `code`, never on `message` text.
- Exit codes: `0` ok, `1` operational (not_found, access_denied, …), `2` bad arguments.
- Optional fields (`dueDate`, `startDate`, `recurrence`, `location`, `notes`, `url`,
  `completionDate`) are **omitted** from JSON when empty — never `null`. Use
  `has("dueDate")` / `.dueDate // "none"` style access, not truthiness of a present key.
- Dates are ISO8601 strings (`dueDate`), `allDay: true` means a date-only due.
- `priority` is one of `"none" | "low" | "medium" | "high"`.
- `creationDate` / `lastModifiedDate` are always populated — use `creationDate` for
  "what did I add recently", dedup, and crash reconciliation; most reminders have no
  `dueDate`, so never rely on due for ordering.
- `startDate` caveat: the sync layer materializes `startDate = dueDate` on newly
  created reminders even when `--start` was never passed. Treat `startDate == dueDate`
  as "not explicitly set" — do not read user intent into it.
- `tags` is a **derived, read-only** array parsed from `#tokens` in the title
  (Reminders renders tags inline). There is no tag write API — do not attempt to
  create/rename/delete tags; report that as an EventKit limitation.

## IDs

Reminders are addressed by an 8-char short `id`. Any unique prefix works in commands
that take an id. An ambiguous prefix fails with code `ambiguous` — retry with more
characters from the target object.

## Core workflows

```sh
# Create and capture the id (no stdout scraping needed)
id=$(reminders add "Ship v1" -l Work -d "friday at 3pm" -p high --json | jq -r .id)

# Read
reminders today --json
reminders list Work --json
reminders list --tag baby --json          # filter by derived tag
reminders tags --json                     # enumerate all tags with counts
reminders search "invoice" --json
reminders show "$id" --json

# recency triage (no due dates needed)
reminders list --all --json | jq 'sort_by(.creationDate) | reverse | .[:10][] | {title, creationDate}'

# Mutate (returns the affected object(s) as JSON)
reminders edit "$id" -d "+3d" --json
reminders done "$id" --json
reminders undone "$id"
reminders delete "$id" --force          # --force is REQUIRED non-interactively
```

## Dates and repeats

- Due: `today`, `tomorrow`, `tonight`, `eod`, `now`, `+3d`, `+2w`, `+6h`,
  `in 3 hours`, `friday`, `next friday at 3pm`, `5pm`, `17:30`, `tomorrow 9:30`,
  `2026-08-01`, `2026-08-01 09:30`. Date-only forms create all-day reminders;
  timed forms also set an alert. `edit -d clear` removes the due date.
- Repeat: `-r daily|weekly|monthly|yearly|weekdays` or `"every 2 weeks"`. `edit -r clear` removes.
- Prefer deterministic forms for scheduling (`2026-08-01 09:30`, `+3d`) after
  resolving the user's intent in their timezone; relative words like `friday`
  depend on the current weekday.

## Guardrails

- Never run `delete` without `--force` in automation (without a TTY it fails closed
  with a usage error rather than prompting — that is intentional).
- `edit` on the wrong id is destructive; resolve the target with `search`/`list --json`
  first and match on `title`, not just position.
- Not supported (EventKit limitation, not a bug): subtasks, tags, flagged, sections,
  attachments, smart lists. Don't retry these; report the limitation.
- The Reminders database must never be read or written directly (SQLite) — this CLI's
  EventKit writes are the only safe mutation path; iCloud sync stays authoritative.
