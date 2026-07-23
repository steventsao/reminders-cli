# reminders-cli

A fast, minimal-footprint CLI for Apple Reminders. Single native Swift binary, zero dependencies, public EventKit API only — no Full Disk Access, no private frameworks, no helper processes.

Grammar is `reminders <verb> ...`, in the spirit of `linear`, `jira`, `gh`.

```console
$ reminders add "Buy milk" -l Groceries -d "tomorrow 9am" -p high
Created a1b2c3d4 Buy milk (Groceries)

$ reminders today
[ ] a1b2c3d4 Buy milk — due 2026-07-23 09:00 — high — Groceries

$ reminders done a1b2c3d4
Completed a1b2c3d4 Buy milk
```

## Why another one?

| | [keith/reminders-cli](https://github.com/keith/reminders-cli) | [viticci/remctl](https://github.com/viticci/remctl) | [BRO3886/rem](https://github.com/BRO3886/rem) | **this** |
|---|---|---|---|---|
| Tech | Swift + EventKit | Python + Swift/ObjC helpers + direct SQLite | Go + cgo EventKit | Swift + EventKit |
| Binary | native, small | Python runtime + helpers | single Go binary | **native, ~1 MB, zero deps** |
| Permissions | Reminders only | **Full Disk Access** + Reminders + Automation | Reminders | Reminders only |
| Private APIs | none | heavy (ReminderKit) | some (tags, flagged) | **none** |
| Grammar | `reminders show Soon` | `remctl ...` | `rem ...` | `reminders <verb> ...` |
| Extras | basic CRUD | sections, templates, smart lists, images… | tags, location, import/export | JSON output, NL dates, short IDs |

This project aims for the intersection: **fast, tiny, safe, scriptable** — and nothing more.

## Install

Requires macOS 13+ and Xcode Command Line Tools (`xcode-select --install`).

```sh
git clone https://github.com/steventsao/reminders-cli.git
cd reminders-cli
make install          # installs to ~/.local/bin (override with PREFIX=/usr/local)
```

Make sure `~/.local/bin` is on your `PATH`. On first run, macOS will ask for Reminders access for your terminal app — approve once.

## Commands

```console
reminders lists                            # all lists (with counts via --all or --json)
reminders list [list] [--completed|--all]  # reminders (default: incomplete, all lists)
reminders add <title> [-l list] [-d due] [-p priority] [--notes text] [--url url]
                [--start date] [-r pattern] [--location lat,lng] [--radius m] [--on-leave]
reminders show <id>                        # full details
reminders edit <id> [new title] [...same flags as add, each also accepting 'clear']
reminders done <id> [id...]                # mark complete
reminders undone <id> [id...]              # mark incomplete
reminders delete <id> [id...] [--force]    # delete (asks for confirmation on a TTY)
reminders today                            # due today or overdue
reminders overdue                          # past due
reminders upcoming [days]                  # due within N days (default 7)
reminders search <query>                   # search titles + notes
```

## Agent-native output

The CLI detects its audience: **human-readable on a TTY, JSON when stdout is piped** — which is always the case when an agent or script invokes it. No need to remember `--json`.

- Force either way: `--json` / `-o json`, or `--plain` / `-o plain`
- Errors are structured too: `{"error": "..."}` on stderr (plain `error: ...` on a TTY), exit code 1
- `delete` refuses to prompt when stdin isn't a terminal — pass `--force` in scripts
- Mutations (`add`, `done`, `edit`, `delete`) return the affected reminder(s) as JSON, so agents can chain on `id`

```console
$ reminders today | jq '.[].title'        # just works, no flags needed
$ reminders done a1b2c3d4 | jq -r '.[0].id'
```

### IDs

Reminders are addressed by an 8-char short ID (a prefix of the EventKit identifier). Any unique prefix works — `reminders done a1b` is fine if unambiguous.

### Due dates

| Input | Meaning |
|---|---|
| `today`, `tomorrow` | all-day |
| `tonight`, `eod`, `now` | timed |
| `+3d`, `+2w`, `+6h` | relative |
| `in 3 hours`, `in 2 days` | relative |
| `friday`, `next friday`, `friday at 3pm` | weekday |
| `5pm`, `17:30`, `tomorrow 9:30` | time (today, or tomorrow if past) |
| `2026-08-01`, `2026-08-01 09:30` | ISO |
| `clear` | remove due date (edit only) |

Timed dues get a matching alert; date-only dues become all-day reminders.

### Priority

`-p none|low|medium|high`

### Recurrence

`-r daily|weekly|monthly|yearly|weekdays` or `"every 2 weeks"` / `"every 3 days"`. On `edit`, `-r clear` removes the repeat. Recurring reminders show a `↻` badge in list output and a `recurrence` field in JSON.

### Location reminders

`--location "37.3318,-122.0312"` adds a geofence alarm that fires when you **arrive** (default) or **leave** (`--on-leave`). `--radius <meters>` sets the geofence size (default 100). On `edit`, `--location clear` removes it. Shown as `📍` in list output and a `location` object in JSON.

### Start dates

`--start <date>` (same date forms as `--due`) sets the reminder's start date; `--start clear` on `edit` removes it. Exposed as `startDate` in JSON.

## Examples

```console
$ reminders add "Ship v1" -l Work -d "friday at 3pm" -p high --url https://github.com
$ reminders add "Pay rent" -d 2026-08-01 -r monthly
$ reminders add "Buy milk" -l Groceries --location "37.3318,-122.0312" --radius 200
$ reminders list Work
[ ] e4f5a6b7 Ship v1 — due 2026-07-24 15:00 — high

$ reminders edit e4f5 -d "+3d"
Updated e4f5a6b7 Ship v1

$ reminders today --json | jq '.[].title'

$ reminders search invoice --completed
```

## Design notes

- **Reads and writes go through EventKit only** (`EKEventStore` save/remove with commit), so Reminders and iCloud own every mutation and sync stays authoritative. There is no SQLite read or write path — unlike remctl, which reads the database directly (requiring Full Disk Access) and must carefully avoid writing to it. No SQLite access, no Full Disk Access prompt, no sync-corruption risk.
- **Startup is ~40 ms** and RSS is a few MB — it's a single statically-linked-ish Swift binary with no argument-parser or async-runtime dependencies.
- **Agent-native I/O**: TTY → human text, pipe → JSON (both stdout and stderr), `--force` required for deletes without a TTY. No interactive prompts can hang an agent.
- Covers the full public reminder surface from Apple's [Creating events and reminders](https://developer.apple.com/documentation/eventkit/creating-events-and-reminders) doc: CRUD, due/start dates, completion, time alarms, recurrence rules, and location alarms.
- Not supported (EventKit doesn't expose them): subtasks, tags, flagged, sections, attachments, smart lists. Use [remctl](https://github.com/viticci/remctl) if you need those.

## License

MIT
