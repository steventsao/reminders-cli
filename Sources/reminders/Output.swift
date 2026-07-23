import EventKit
import Foundation

private let iso: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime]
    return f
}()

func isoString(_ date: Date) -> String { iso.string(from: date) }

/// Machine-readable view of a reminder.
struct LocationJSON: Codable {
    let title: String
    let latitude: Double
    let longitude: Double
    let radius: Double
    let proximity: String // "arrive" | "leave"
}

struct ReminderJSON: Codable {
    let id: String
    let title: String
    let list: String
    let completed: Bool
    let dueDate: String?
    let allDay: Bool
    let startDate: String?
    let priority: String
    let recurrence: String?
    let location: LocationJSON?
    let notes: String?
    let url: String?
    let tags: [String] // derived from the title, read-only
    let creationDate: String?
    let lastModifiedDate: String?
    let completionDate: String?

    init(_ r: EKReminder) {
        id = shortID(r.calendarItemIdentifier)
        title = r.title ?? ""
        list = r.calendar.title
        completed = r.isCompleted
        if let comps = r.dueDateComponents, let date = Calendar.current.date(from: comps) {
            dueDate = isoString(date)
            allDay = comps.hour == nil
        } else {
            dueDate = nil
            allDay = false
        }
        startDate = r.startDateComponents.flatMap { Calendar.current.date(from: $0) }.map(isoString)
        priority = priorityName(r.priority)
        recurrence = recurrenceDescription(r)
        if let alarm = r.alarms?.first(where: { $0.structuredLocation != nil }),
           let loc = alarm.structuredLocation, let geo = loc.geoLocation {
            location = LocationJSON(
                title: loc.title ?? "",
                latitude: geo.coordinate.latitude,
                longitude: geo.coordinate.longitude,
                radius: loc.radius,
                proximity: alarm.proximity == .leave ? "leave" : "arrive")
        } else {
            location = nil
        }
        notes = (r.notes?.isEmpty == false) ? r.notes : nil
        url = r.url?.absoluteString
        tags = reminderTags(r)
        creationDate = r.creationDate.map(isoString)
        lastModifiedDate = r.lastModifiedDate.map(isoString)
        completionDate = r.completionDate.map(isoString)
    }
}

/// Structured error envelope: {"error": {"code": ..., "message": ..., "detail": ...}}
struct ErrorEnvelope: Encodable {
    struct Body: Encodable {
        let code: String
        let message: String
        let detail: String?
    }
    let error: Body
}

func errorJSON(code: String, message: String, detail: String? = nil) -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    guard let data = try? encoder.encode(ErrorEnvelope(error: .init(code: code, message: message, detail: detail))) else {
        return "{\"error\":{\"code\":\"internal\",\"message\":\"encoding failure\"}}"
    }
    return String(decoding: data, as: UTF8.self)
}

func printJSON<T: Encodable>(_ value: T) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let data = try encoder.encode(value)
    print(String(decoding: data, as: UTF8.self))
}

private let dueFormatter: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd"
    return f
}()

private let dueTimeFormatter: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd HH:mm"
    return f
}()

func dueString(_ r: EKReminder) -> String? {
    guard let comps = r.dueDateComponents, let date = Calendar.current.date(from: comps) else { return nil }
    return comps.hour == nil ? dueFormatter.string(from: date) : dueTimeFormatter.string(from: date)
}

/// One line per reminder: `[ ] a1b2c3d4 Buy groceries — due 2026-07-23 09:00 — high — Work`
func printLine(_ r: EKReminder, showList: Bool) {
    let checkbox = r.isCompleted ? "[x]" : "[ ]"
    var parts = [checkbox, shortID(r.calendarItemIdentifier), r.title ?? ""]
    var meta: [String] = []
    if let due = dueString(r) { meta.append("due \(due)") }
    if let recurrence = recurrenceDescription(r) { meta.append("↻ \(recurrence)") }
    if let alarm = r.alarms?.first(where: { $0.structuredLocation != nil }),
       let loc = alarm.structuredLocation {
        meta.append("📍 \(loc.title ?? "location")\(alarm.proximity == .leave ? " (leave)" : "")")
    }
    if r.priority > 0 { meta.append(priorityName(r.priority)) }
    if showList { meta.append(r.calendar.title) }
    if !meta.isEmpty { parts.append("— " + meta.joined(separator: " — ")) }
    print(parts.joined(separator: " "))
}

func printDetail(_ r: EKReminder) {
    print("\(r.isCompleted ? "[x]" : "[ ]") \(r.title ?? "")")
    print("  id:        \(shortID(r.calendarItemIdentifier))")
    print("  list:      \(r.calendar.title)")
    if let due = dueString(r) { print("  due:       \(due)") }
    if let start = r.startDateComponents.flatMap({ Calendar.current.date(from: $0) }) {
        print("  start:     \(isoString(start))")
    }
    if let recurrence = recurrenceDescription(r) { print("  repeats:   \(recurrence)") }
    if let alarm = r.alarms?.first(where: { $0.structuredLocation != nil }),
       let loc = alarm.structuredLocation, let geo = loc.geoLocation {
        let direction = alarm.proximity == .leave ? "leaving" : "arriving"
        print("  location:  \(loc.title ?? "") (\(geo.coordinate.latitude), \(geo.coordinate.longitude), \(Int(loc.radius))m, \(direction))")
    }
    if r.priority > 0 { print("  priority:  \(priorityName(r.priority))") }
    if let url = r.url { print("  url:       \(url.absoluteString)") }
    if let notes = r.notes, !notes.isEmpty { print("  notes:     \(notes)") }
    if let completion = r.completionDate { print("  completed: \(isoString(completion))") }
}

/// Due first (nil last), then title.
func sortReminders(_ reminders: [EKReminder]) -> [EKReminder] {
    reminders.sorted { a, b in
        let da = a.dueDateComponents.flatMap { Calendar.current.date(from: $0) } ?? .distantFuture
        let db = b.dueDateComponents.flatMap { Calendar.current.date(from: $0) } ?? .distantFuture
        if da != db { return da < db }
        return (a.title ?? "") < (b.title ?? "")
    }
}

func emit(_ reminders: [EKReminder], json: Bool, showList: Bool) throws {
    let sorted = sortReminders(reminders)
    if json {
        try printJSON(sorted.map(ReminderJSON.init))
    } else {
        sorted.forEach { printLine($0, showList: showList) }
    }
}
