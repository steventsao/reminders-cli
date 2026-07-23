import CoreLocation
import EventKit
import Foundation

enum StoreError: Error, CustomStringConvertible {
    case accessDenied
    case notFound(String)
    case ambiguous(String, [String])
    case listNotFound(String)
    case noDefaultList

    var description: String {
        switch self {
        case .accessDenied:
            return "Reminders access denied. Grant access in System Settings > Privacy & Security > Reminders."
        case .notFound(let id):
            return "no reminder matches id '\(id)'"
        case .ambiguous(let id, let matches):
            return "id '\(id)' is ambiguous; matches: \(matches.joined(separator: ", "))"
        case .listNotFound(let name):
            return "no list named '\(name)' (see `reminders lists`)"
        case .noDefaultList:
            return "no default reminders list; pass --list"
        }
    }

    /// Stable machine-readable code for JSON error envelopes.
    var code: String {
        switch self {
        case .accessDenied: return "access_denied"
        case .notFound: return "not_found"
        case .ambiguous: return "ambiguous"
        case .listNotFound: return "list_not_found"
        case .noDefaultList: return "no_default_list"
        }
    }

    /// The offending id or list name, when applicable.
    var detail: String? {
        switch self {
        case .notFound(let id), .ambiguous(let id, _), .listNotFound(let id): return id
        default: return nil
        }
    }
}

/// Display ID: first 8 chars of the EventKit identifier, dash-free. Unique-prefix addressable.
func shortID(_ identifier: String) -> String {
    String(identifier.replacingOccurrences(of: "-", with: "").lowercased().prefix(8))
}

final class Store {
    let eventStore = EKEventStore()

    func authorize() async throws {
        let status = EKEventStore.authorizationStatus(for: .reminder)
        switch status {
        case .notDetermined:
            let granted: Bool
            if #available(macOS 14, *) {
                granted = (try? await eventStore.requestFullAccessToReminders()) ?? false
            } else {
                granted = await withCheckedContinuation { cont in
                    eventStore.requestAccess(to: .reminder) { ok, _ in cont.resume(returning: ok) }
                }
            }
            guard granted else { throw StoreError.accessDenied }
        case .denied, .restricted:
            throw StoreError.accessDenied
        default:
            if #available(macOS 14, *), status == .writeOnly {
                throw StoreError.accessDenied
            }
        }
    }

    /// Fetches every reminder (completed and incomplete) across all lists.
    func allReminders() async -> [EKReminder] {
        let predicate = eventStore.predicateForReminders(in: nil)
        return await withCheckedContinuation { cont in
            eventStore.fetchReminders(matching: predicate) { cont.resume(returning: $0 ?? []) }
        }
    }

    func lists() -> [EKCalendar] {
        eventStore.calendars(for: .reminder).sorted { $0.title.localizedCompare($1.title) == .orderedAscending }
    }

    /// Exact match first, then case-insensitive.
    func calendar(named name: String) throws -> EKCalendar {
        let all = eventStore.calendars(for: .reminder)
        if let exact = all.first(where: { $0.title == name }) { return exact }
        if let ci = all.first(where: { $0.title.localizedCaseInsensitiveCompare(name) == .orderedSame }) { return ci }
        throw StoreError.listNotFound(name)
    }

    func defaultCalendar() throws -> EKCalendar {
        guard let cal = eventStore.defaultCalendarForNewReminders() else { throw StoreError.noDefaultList }
        return cal
    }

    /// Resolves a short ID (any unique prefix) to a reminder.
    func resolve(_ id: String, in reminders: [EKReminder]) throws -> EKReminder {
        let needle = id.lowercased()
        let matches = reminders.filter {
            $0.calendarItemIdentifier.lowercased().hasPrefix(needle)
                || shortID($0.calendarItemIdentifier).hasPrefix(needle)
        }
        if matches.count == 1 { return matches[0] }
        if matches.isEmpty { throw StoreError.notFound(id) }
        throw StoreError.ambiguous(id, matches.map { shortID($0.calendarItemIdentifier) })
    }

    func save(_ reminder: EKReminder) throws {
        try eventStore.save(reminder, commit: true)
    }

    func delete(_ reminder: EKReminder) throws {
        try eventStore.remove(reminder, commit: true)
    }

    /// Applies a due date to a reminder. Timed dues also get a matching absolute alarm
    /// so Reminders.app actually fires a notification. Location alarms are preserved.
    func apply(due: ParsedDue?, to reminder: EKReminder) {
        let locationAlarms = (reminder.alarms ?? []).filter { $0.structuredLocation != nil }
        guard let due else {
            reminder.dueDateComponents = nil
            reminder.alarms = locationAlarms.isEmpty ? nil : locationAlarms
            return
        }
        var components = due.components
        components.timeZone = .current
        reminder.dueDateComponents = components
        if due.hasTime, let date = due.date {
            reminder.alarms = locationAlarms + [EKAlarm(absoluteDate: date)]
        } else {
            reminder.alarms = locationAlarms.isEmpty ? nil : locationAlarms
        }
    }

    /// Adds a geofence alarm (fires on arrival by default, or departure with onLeave).
    func applyLocation(latitude: Double, longitude: Double, radius: Double, onLeave: Bool, to reminder: EKReminder) {
        let location = EKStructuredLocation(title: reminder.title ?? "Location")
        location.geoLocation = CLLocation(latitude: latitude, longitude: longitude)
        location.radius = radius
        let alarm = EKAlarm()
        alarm.structuredLocation = location
        alarm.proximity = onLeave ? .leave : .enter
        var alarms = (reminder.alarms ?? []).filter { $0.structuredLocation == nil }
        alarms.append(alarm)
        reminder.alarms = alarms
    }

    func clearLocation(from reminder: EKReminder) {
        let remaining = (reminder.alarms ?? []).filter { $0.structuredLocation == nil }
        reminder.alarms = remaining.isEmpty ? nil : remaining
    }

    /// Parses a "lat,lng" location value.
    func parseLocation(_ raw: String) throws -> (lat: Double, lng: Double) {
        let parts = raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2, let lat = Double(parts[0]), let lng = Double(parts[1]),
              (-90...90).contains(lat), (-180...180).contains(lng) else {
            throw CLIError.invalidInput("invalid location '\(raw)' (use \"lat,lng\", e.g. \"37.3318,-122.0312\")")
        }
        return (lat, lng)
    }
}
