import EventKit
import Foundation

/// Parses a recurrence pattern into an EKRecurrenceRule.
///
/// Supported: `daily`, `weekly`, `monthly`, `yearly`,
/// `every 2 days|weeks|months|years`, `weekdays`.
func parseRecurrence(_ raw: String) throws -> EKRecurrenceRule {
    let input = raw.trimmingCharacters(in: .whitespaces).lowercased()

    if input == "weekdays" {
        let days = (2...6).map { EKRecurrenceDayOfWeek(EKWeekday(rawValue: $0)!) }
        return EKRecurrenceRule(
            recurrenceWith: .weekly, interval: 1, daysOfTheWeek: days,
            daysOfTheMonth: nil, monthsOfTheYear: nil, weeksOfTheYear: nil,
            daysOfTheYear: nil, setPositions: nil, end: nil)
    }

    func rule(_ freq: EKRecurrenceFrequency, _ interval: Int) -> EKRecurrenceRule {
        EKRecurrenceRule(
            recurrenceWith: freq, interval: interval, daysOfTheWeek: nil,
            daysOfTheMonth: nil, monthsOfTheYear: nil, weeksOfTheYear: nil,
            daysOfTheYear: nil, setPositions: nil, end: nil)
    }

    switch input {
    case "daily", "day", "every day": return rule(.daily, 1)
    case "weekly", "week", "every week": return rule(.weekly, 1)
    case "monthly", "month", "every month": return rule(.monthly, 1)
    case "yearly", "year", "annually", "every year": return rule(.yearly, 1)
    default: break
    }

    if let m = input.wholeMatch(of: #/^every (\d+) (days?|weeks?|months?|years?)$/#) {
        let n = Int(m.1)!
        guard n > 0 else { throw CLIError.invalidInput("recurrence interval must be positive") }
        switch m.2 {
        case "day", "days": return rule(.daily, n)
        case "week", "weeks": return rule(.weekly, n)
        case "month", "months": return rule(.monthly, n)
        default: return rule(.yearly, n)
        }
    }

    throw CLIError.invalidInput(
        "invalid recurrence '\(raw)' (use daily|weekly|monthly|yearly|weekdays|\"every 2 weeks\")")
}

/// Human-readable description of a reminder's first recurrence rule, e.g. "weekly", "every 2 weeks".
func recurrenceDescription(_ r: EKReminder) -> String? {
    guard let rule = r.recurrenceRules?.first else { return nil }
    let unit: String
    switch rule.frequency {
    case .daily: unit = rule.interval == 1 ? "day" : "days"
    case .weekly: unit = rule.interval == 1 ? "week" : "weeks"
    case .monthly: unit = rule.interval == 1 ? "month" : "months"
    case .yearly: unit = rule.interval == 1 ? "year" : "years"
    @unknown default: return "repeating"
    }
    if rule.frequency == .weekly, let days = rule.daysOfTheWeek, !days.isEmpty {
        let names = days.map { $0.shortName }
        return "weekly (\(names.joined(separator: ", ")))"
    }
    if rule.interval == 1 {
        switch rule.frequency {
        case .daily: return "daily"
        case .weekly: return "weekly"
        case .monthly: return "monthly"
        case .yearly: return "yearly"
        @unknown default: return "repeating"
        }
    }
    return "every \(rule.interval) \(unit)"
}

private extension EKRecurrenceDayOfWeek {
    var shortName: String {
        switch dayOfTheWeek {
        case .monday: return "Mon"
        case .tuesday: return "Tue"
        case .wednesday: return "Wed"
        case .thursday: return "Thu"
        case .friday: return "Fri"
        case .saturday: return "Sat"
        case .sunday: return "Sun"
        @unknown default: return "?"
        }
    }
}
