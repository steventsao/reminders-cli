import EventKit
import Foundation

enum Commands {
    static let version = "1.0.0"

    static func run(_ argv: [String]) async throws {
        if argv.first == "--version" {
            print("reminders \(version)")
            return
        }
        if argv.first == "-h" || argv.first == "--help" {
            print(usage)
            return
        }
        if let first = argv.first, first.hasPrefix("-") {
            throw CLIError.unknownFlag(first)
        }
        guard let command = argv.first else {
            print(usage)
            return
        }
        // schema is machine-oriented and needs no store access
        if command == "schema" {
            print(schemaJSON)
            return
        }
        let args = try Arguments.parse(Array(argv.dropFirst()))
        if args.has("help") {
            print(usage)
            return
        }

        // Cheap arg validation before touching EventKit/TCC, so agents without
        // Reminders permission still get precise usage errors.
        let needsPositional: Set<String> = [
            "add", "show", "edit", "done", "complete", "undone", "uncomplete", "delete", "rm", "search",
        ]
        if needsPositional.contains(command), args.positional.isEmpty {
            throw CLIError.usage("missing required argument for '\(command)'; see `reminders --help`")
        }

        let store = Store()
        try await store.authorize()

        switch command {
        case "lists": try await lists(store, args)
        case "list", "ls": try await list(store, args)
        case "add": try await add(store, args)
        case "show": try await show(store, args)
        case "edit": try await edit(store, args)
        case "done", "complete": try await setCompleted(store, args, completed: true)
        case "undone", "uncomplete": try await setCompleted(store, args, completed: false)
        case "delete", "rm": try await delete(store, args)
        case "today": try await today(store, args)
        case "overdue": try await overdue(store, args)
        case "upcoming": try await upcoming(store, args)
        case "search": try await search(store, args)
        case "tags": try await tags(store, args)
        default:
            throw CLIError.usage("unknown command '\(command)'\n\n\(usage)")
        }
    }

    // MARK: - lists

    private static func lists(_ store: Store, _ args: Arguments) async throws {
        let calendars = store.lists()
        var counts: [String: Int] = [:]
        if args.has("all") || args.wantsJSON {
            for r in await store.allReminders() where !r.isCompleted {
                counts[r.calendar.calendarIdentifier, default: 0] += 1
            }
        }
        if args.wantsJSON {
            struct ListJSON: Codable { let name: String; let incomplete: Int; let source: String }
            try printJSON(calendars.map {
                ListJSON(name: $0.title, incomplete: counts[$0.calendarIdentifier] ?? 0, source: $0.source.title)
            })
        } else {
            for cal in calendars {
                let count = counts[cal.calendarIdentifier].map { " (\($0))" } ?? ""
                print("\(cal.title)\(count)")
            }
        }
    }

    // MARK: - list

    private static func list(_ store: Store, _ args: Arguments) async throws {
        var reminders = await store.allReminders()
        var showList = true
        if let name = args.value("list") ?? args.positional.first {
            let cal = try store.calendar(named: name)
            reminders = reminders.filter { $0.calendar.calendarIdentifier == cal.calendarIdentifier }
            showList = false
        }
        reminders = applyTagFilter(reminders, args)
        reminders = applyCompletionFilter(reminders, args)
        try emit(reminders, json: args.wantsJSON, showList: showList)
    }

    // MARK: - tags

    /// Distinct derived tags with counts (read-only; tags are parsed from titles).
    private static func tags(_ store: Store, _ args: Arguments) async throws {
        var counts: [String: Int] = [:]
        for r in await store.allReminders() {
            if !args.has("all"), r.isCompleted { continue }
            for tag in Set(reminderTags(r).map { $0.lowercased() }) {
                counts[tag, default: 0] += 1
            }
        }
        let sorted = counts.sorted { $0.key < $1.key }
        if args.wantsJSON {
            struct TagJSON: Codable { let tag: String; let count: Int }
            try printJSON(sorted.map { TagJSON(tag: $0.key, count: $0.value) })
        } else {
            for (tag, count) in sorted { print("#\(tag) (\(count))") }
        }
    }

    // MARK: - add

    private static func add(_ store: Store, _ args: Arguments) async throws {
        let title = args.positional.joined(separator: " ")
        guard !title.isEmpty else { throw CLIError.usage("usage: reminders add <title> [-l list] [-d due] [-p priority] [--notes text] [--url url]") }

        let reminder = EKReminder(eventStore: store.eventStore)
        reminder.title = args.value("title") ?? title
        reminder.calendar = try args.value("list").map { try store.calendar(named: $0) } ?? store.defaultCalendar()

        if let dueRaw = args.value("due") {
            guard let due = DueParser.parse(dueRaw) else {
                throw CLIError.invalidInput("could not parse due date '\(dueRaw)' (e.g. today, tomorrow, 2026-08-01 09:30, friday at 3pm, +3d)")
            }
            store.apply(due: due, to: reminder)
        }
        if let p = args.value("priority") { reminder.priority = try parsePriority(p) }
        if let notes = args.value("notes") { reminder.notes = notes }
        if let urlRaw = args.value("url") {
            guard let url = URL(string: urlRaw) else { throw CLIError.invalidInput("invalid url '\(urlRaw)'") }
            reminder.url = url
        }
        if let startRaw = args.value("start") {
            guard let parsed = DueParser.parse(startRaw) else {
                throw CLIError.invalidInput("could not parse start date '\(startRaw)'")
            }
            var comps = parsed.components
            comps.timeZone = .current
            reminder.startDateComponents = comps
        }
        if let repeatRaw = args.value("repeat") {
            reminder.recurrenceRules = [try parseRecurrence(repeatRaw)]
        }
        if let locRaw = args.value("location") {
            let (lat, lng) = try store.parseLocation(locRaw)
            store.applyLocation(latitude: lat, longitude: lng, radius: try parseRadius(args),
                                onLeave: args.has("on-leave"), to: reminder)
        }

        try store.save(reminder)
        if args.wantsJSON {
            try printJSON(ReminderJSON(reminder))
        } else {
            print("Created \(shortID(reminder.calendarItemIdentifier)) \(reminder.title ?? "") (\(reminder.calendar.title))")
        }
    }

    // MARK: - show

    private static func show(_ store: Store, _ args: Arguments) async throws {
        let r = try await resolveOne(store, args)
        if args.wantsJSON { try printJSON(ReminderJSON(r)) } else { printDetail(r) }
    }

    // MARK: - edit

    private static func edit(_ store: Store, _ args: Arguments) async throws {
        let r = try await resolveOne(store, args)
        var changed = false

        if let title = args.value("title") { r.title = title; changed = true }
        if args.positional.count > 1 {
            r.title = args.positional.dropFirst().joined(separator: " ")
            changed = true
        }
        if let listName = args.value("list") {
            r.calendar = try store.calendar(named: listName)
            changed = true
        }
        if let dueRaw = args.value("due") {
            if dueRaw == "clear" {
                store.apply(due: nil, to: r)
            } else {
                guard let due = DueParser.parse(dueRaw) else {
                    throw CLIError.invalidInput("could not parse due date '\(dueRaw)' (or use 'clear')")
                }
                store.apply(due: due, to: r)
            }
            changed = true
        }
        if let p = args.value("priority") { r.priority = try parsePriority(p); changed = true }
        if let notes = args.value("notes") { r.notes = notes.isEmpty ? nil : notes; changed = true }
        if let urlRaw = args.value("url") {
            r.url = urlRaw == "clear" ? nil : URL(string: urlRaw)
            changed = true
        }
        if let startRaw = args.value("start") {
            if startRaw == "clear" {
                r.startDateComponents = nil
            } else {
                guard let parsed = DueParser.parse(startRaw) else {
                    throw CLIError.invalidInput("could not parse start date '\(startRaw)' (or use 'clear')")
                }
                var comps = parsed.components
                comps.timeZone = .current
                r.startDateComponents = comps
            }
            changed = true
        }
        if let repeatRaw = args.value("repeat") {
            r.recurrenceRules = repeatRaw == "clear" ? nil : [try parseRecurrence(repeatRaw)]
            changed = true
        }
        if let locRaw = args.value("location") {
            if locRaw == "clear" || locRaw == "none" {
                store.clearLocation(from: r)
            } else {
                let (lat, lng) = try store.parseLocation(locRaw)
                store.applyLocation(latitude: lat, longitude: lng, radius: try parseRadius(args),
                                    onLeave: args.has("on-leave"), to: r)
            }
            changed = true
        }
        guard changed else { throw CLIError.usage("nothing to change; pass --title/-l/-d/-p/--notes/--url/--start/--repeat/--location") }

        try store.save(r)
        if args.wantsJSON {
            try printJSON(ReminderJSON(r))
        } else {
            print("Updated \(shortID(r.calendarItemIdentifier)) \(r.title ?? "")")
        }
    }

    // MARK: - done / undone

    private static func setCompleted(_ store: Store, _ args: Arguments, completed: Bool) async throws {
        guard !args.positional.isEmpty else {
            throw CLIError.usage("usage: reminders \(completed ? "done" : "undone") <id> [id...]")
        }
        let verb = completed ? "Completed" : "Uncompleted"
        var updated: [ReminderJSON] = []
        for id in args.positional {
            let all = await store.allReminders()
            let r = try store.resolve(id, in: all)
            r.isCompleted = completed
            try store.save(r)
            updated.append(ReminderJSON(r))
            if !args.wantsJSON { print("\(verb) \(shortID(r.calendarItemIdentifier)) \(r.title ?? "")") }
        }
        if args.wantsJSON { try printJSON(updated) }
    }

    // MARK: - delete

    private static func delete(_ store: Store, _ args: Arguments) async throws {
        guard !args.positional.isEmpty else { throw CLIError.usage("usage: reminders delete <id> [id...] [--force]") }
        let all = await store.allReminders()
        let targets = try args.positional.map { try store.resolve($0, in: all) }

        if !args.has("force") && isatty(STDIN_FILENO) != 0 {
            fputs("Delete \(targets.count) reminder(s)? [y/N] ", stderr)
            guard readLine()?.lowercased() == "y" else {
                fputs("Aborted.\n", stderr)
                return
            }
        } else if !args.has("force") {
            throw CLIError.usage("delete requires --force when stdin is not a terminal")
        }

        var deleted: [ReminderJSON] = []
        for r in targets {
            deleted.append(ReminderJSON(r))
            try store.delete(r)
            if !args.wantsJSON { print("Deleted \(shortID(r.calendarItemIdentifier)) \(r.title ?? "")") }
        }
        if args.wantsJSON { try printJSON(deleted) }
    }

    // MARK: - today / overdue / upcoming

    private static func today(_ store: Store, _ args: Arguments) async throws {
        let cal = Calendar.current
        let start = cal.startOfDay(for: Date())
        let end = cal.date(byAdding: .day, value: 1, to: start)!
        let reminders = await store.allReminders().filter { r in
            guard !r.isCompleted, let d = dueDate(r) else { return false }
            return d < end
        }
        try emit(reminders, json: args.wantsJSON, showList: true)
    }

    private static func overdue(_ store: Store, _ args: Arguments) async throws {
        let start = Calendar.current.startOfDay(for: Date())
        let reminders = await store.allReminders().filter { r in
            guard !r.isCompleted, let d = dueDate(r) else { return false }
            return d < start
        }
        try emit(reminders, json: args.wantsJSON, showList: true)
    }

    private static func upcoming(_ store: Store, _ args: Arguments) async throws {
        let days = try args.value("days").map { raw -> Int in
            guard let n = Int(raw), n > 0 else { throw CLIError.invalidInput("--days must be a positive integer") }
            return n
        } ?? (args.positional.first.flatMap(Int.init) ?? 7)
        let cal = Calendar.current
        let start = cal.startOfDay(for: Date())
        let end = cal.date(byAdding: .day, value: days + 1, to: start)!
        let reminders = await store.allReminders().filter { r in
            guard !r.isCompleted, let d = dueDate(r) else { return false }
            return d >= start && d < end
        }
        try emit(reminders, json: args.wantsJSON, showList: true)
    }

    // MARK: - search

    private static func search(_ store: Store, _ args: Arguments) async throws {
        let query = args.positional.joined(separator: " ")
        guard !query.isEmpty else { throw CLIError.usage("usage: reminders search <query> [--completed]") }
        var reminders = await store.allReminders().filter { r in
            (r.title ?? "").localizedCaseInsensitiveContains(query)
                || (r.notes ?? "").localizedCaseInsensitiveContains(query)
        }
        reminders = applyTagFilter(reminders, args)
        reminders = applyCompletionFilter(reminders, args)
        try emit(reminders, json: args.wantsJSON, showList: true)
    }

    // MARK: - helpers

    private static func parseRadius(_ args: Arguments) throws -> Double {
        guard let raw = args.value("radius") else { return 100 }
        guard let r = Double(raw), r > 0 else { throw CLIError.invalidInput("--radius must be meters > 0") }
        return r
    }

    private static func dueDate(_ r: EKReminder) -> Date? {
        r.dueDateComponents.flatMap { Calendar.current.date(from: $0) }
    }

    private static func applyTagFilter(_ reminders: [EKReminder], _ args: Arguments) -> [EKReminder] {
        guard let tag = args.value("tag") else { return reminders }
        let needle = tag.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        return reminders.filter { reminderTags($0).contains { $0.lowercased() == needle } }
    }

    private static func applyCompletionFilter(_ reminders: [EKReminder], _ args: Arguments) -> [EKReminder] {
        if args.has("all") { return reminders }
        if args.has("completed") { return reminders.filter(\.isCompleted) }
        return reminders.filter { !$0.isCompleted }
    }

    private static func resolveOne(_ store: Store, _ args: Arguments) async throws -> EKReminder {
        guard let id = args.positional.first else {
            throw CLIError.usage("missing reminder id")
        }
        let all = await store.allReminders()
        return try store.resolve(id, in: all)
    }

    // MARK: - schema

    /// Machine-discoverable contract: commands, JSON fields, error codes, env vars.
    static let schemaJSON = """
        {
          "name": "reminders",
          "version": "\(version)",
          "commands": {
            "lists": { "description": "Show all lists", "flags": ["--all", "--json"] },
            "list": { "aliases": ["ls"], "description": "Show reminders (default: incomplete, all lists)", "args": ["list?"], "flags": ["--list", "--tag", "--completed", "--all", "--json"] },
            "tags": { "description": "Distinct tags derived from titles, with counts (read-only)", "flags": ["--all", "--json"] },
            "add": { "description": "Create a reminder", "args": ["title"], "flags": ["--list", "--due", "--priority", "--notes", "--url", "--start", "--repeat", "--location", "--radius", "--on-leave", "--json"], "returns": "reminder" },
            "show": { "description": "Show reminder details", "args": ["id"], "flags": ["--json"], "returns": "reminder" },
            "edit": { "description": "Update a reminder ('clear' removes due/start/repeat/location/url)", "args": ["id", "new title?"], "flags": ["--title", "--list", "--due", "--priority", "--notes", "--url", "--start", "--repeat", "--location", "--radius", "--on-leave", "--json"], "returns": "reminder" },
            "done": { "aliases": ["complete"], "description": "Mark complete", "args": ["id..."], "flags": ["--json"], "returns": "reminder[]" },
            "undone": { "aliases": ["uncomplete"], "description": "Mark incomplete", "args": ["id..."], "flags": ["--json"], "returns": "reminder[]" },
            "delete": { "aliases": ["rm"], "description": "Delete reminders (--force required when stdin is not a TTY)", "args": ["id..."], "flags": ["--force", "--json"], "returns": "reminder[]" },
            "today": { "description": "Due today or overdue", "flags": ["--json"], "returns": "reminder[]" },
            "overdue": { "description": "Past due", "flags": ["--json"], "returns": "reminder[]" },
            "upcoming": { "description": "Due within N days", "args": ["days?"], "flags": ["--days", "--json"], "returns": "reminder[]" },
            "search": { "description": "Search titles and notes", "args": ["query"], "flags": ["--tag", "--completed", "--json"], "returns": "reminder[]" },
            "schema": { "description": "This document" }
          },
          "reminder": {
            "alwaysPresent": {
              "id": "string — 8-char short id; any unique prefix accepted by id-taking commands",
              "title": "string",
              "list": "string — list name",
              "completed": "boolean",
              "allDay": "boolean — true when due has no time component",
              "priority": "\\"none\\" | \\"low\\" | \\"medium\\" | \\"high\\"",
              "tags": "string[] — derived from #tokens in the title; read-only, may be empty",
              "creationDate": "ISO8601 string — populated on all persisted reminders",
              "lastModifiedDate": "ISO8601 string — populated on all persisted reminders"
            },
            "omittedWhenEmpty": {
              "dueDate": "ISO8601 string",
              "startDate": "ISO8601 string — note: the sync layer materializes startDate=dueDate on newly created reminders even without --start; treat equality with dueDate as 'not explicitly set'",
              "recurrence": "string — e.g. \\"daily\\", \\"weekly (Mon, Wed, Fri)\\", \\"every 2 weeks\\"",
              "location": "object — { title, latitude, longitude, radius, proximity: \\"arrive\\"|\\"leave\\" }",
              "notes": "string",
              "url": "string",
              "completionDate": "ISO8601 string"
            }
          },
          "errors": {
            "envelope": "{\\"error\\": {\\"code\\": string, \\"message\\": string, \\"detail\\"?: string}} on stderr when JSON mode is on",
            "codes": ["usage", "unknown_flag", "missing_value", "invalid_input", "access_denied", "not_found", "ambiguous", "list_not_found", "no_default_list", "internal"],
            "exitCodes": { "0": "success", "1": "operational error", "2": "bad arguments / usage" }
          },
          "output": {
            "default": "human-readable text, even when piped",
            "jsonOptIn": ["--json", "-o json", "REMINDERS_JSON=1", "REMINDERS_OUTPUT=json"],
            "plainOverride": ["--plain", "-o plain"]
          },
          "dueDateForms": ["today", "tomorrow", "tonight", "eod", "now", "+3d", "+2w", "+6h", "in 3 hours", "friday", "next friday at 3pm", "5pm", "17:30", "tomorrow 9:30", "2026-08-01", "2026-08-01 09:30", "clear (edit only)"],
          "repeatForms": ["daily", "weekly", "monthly", "yearly", "weekdays", "every 2 weeks", "every 3 days", "clear (edit only)"]
        }
        """

    // MARK: - usage

    static let usage = """
        reminders — fast, minimal CLI for Apple Reminders

        Usage: reminders <command> [args] [flags]

        Commands:
          lists                          Show all lists
          tags                           Show derived tags with counts (read-only)
          list, ls [list] [--all|--completed] [--tag name]
                                         Show reminders (default: incomplete, all lists)
          add <title> [-l list] [-d due] [-p priority] [--notes text] [--url url]
                      [--start date] [-r pattern] [--location lat,lng] [--radius m] [--on-leave]
                                         Create a reminder
          show <id>                      Show reminder details
          edit <id> [new title] [-l list] [-d due|clear] [-p priority] [--notes text] [--url url|clear]
                      [--start date|clear] [-r pattern|clear] [--location lat,lng|clear] [--radius m] [--on-leave]
                                         Update a reminder
          done <id> [id...]              Mark complete
          undone <id> [id...]            Mark incomplete
          delete, rm <id> [id...] [-f]   Delete reminders
          today                          Due or overdue today
          overdue                        Past due
          upcoming [days]                Due in the next N days (default 7)
          search <query> [--tag name]    Search titles and notes
          schema                         Machine-readable command/JSON/error contract

        Output:
          Default is human-readable text (even when piped). JSON is opt-in:
          --json / -o json, REMINDERS_JSON=1, or REMINDERS_OUTPUT=json.
          --plain / -o plain forces text. With JSON on, errors are
          {"error":{"code","message"}} on stderr; exit 2 = bad args, 1 = operational.

        Flags:
          -l, --list <name>              Target list
          -d, --due <date>               today, tomorrow, tonight, eod, now, +3d, +2w, +6h,
                                         in 3 hours, friday, next friday at 3pm, 5pm, 17:30,
                                         2026-08-01, "2026-08-01 09:30" (or 'clear' on edit)
          -p, --priority <level>         none | low | medium | high
          -r, --repeat <pattern>         daily | weekly | monthly | yearly | weekdays | "every 2 weeks"
          --start <date>                 Start date (same forms as --due)
          --location <lat,lng>           Geofence alarm (fires on arrival; --on-leave for departure)
          --radius <meters>              Geofence radius (default 100)
          --tag <name>                   Filter by tag (derived from #tokens in titles)
          -f, --force                    Skip delete confirmation
          -h, --help                     Show this help
          --json / --plain               Output mode (see above)

        Examples:
          reminders add "Buy milk" -l Groceries -d "tomorrow 9am" -p high
          reminders add "Pay rent" -d 2026-08-01 -r monthly
          reminders add "Take out trash" --location "37.3318,-122.0312" --on-leave
          reminders list Work
          reminders today --json
          reminders done a1b2c3d4
          reminders edit a1b2c3d4 -d "+3d"
        """
}
