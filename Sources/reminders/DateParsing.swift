import Foundation

/// A parsed due date: calendar components plus whether a clock time was specified.
struct ParsedDue {
    let components: DateComponents
    let hasTime: Bool

    var date: Date? { Calendar.current.date(from: components) }
}

enum DueParser {
    private static let weekdays: [String: Int] = [
        "sunday": 1, "monday": 2, "tuesday": 3, "wednesday": 4,
        "thursday": 5, "friday": 6, "saturday": 7,
    ]

    /// Parses natural-language and ISO due dates.
    ///
    /// Supported: `today`, `tonight`, `tomorrow`, `eod`, `now`, `+3d`/`+2w`/`+6h`,
    /// `in 3 hours`/`in 2 days`, weekday names (`friday`, `next friday`),
    /// `YYYY-MM-DD`, `YYYY-MM-DD HH:MM`, times (`5pm`, `17:30`),
    /// and combos (`tomorrow 9:30`, `friday at 3pm`).
    static func parse(_ raw: String, now: Date = Date()) -> ParsedDue? {
        let cal = Calendar.current
        let input = raw.trimmingCharacters(in: .whitespaces).lowercased()
        guard !input.isEmpty else { return nil }

        func dayOnly(_ date: Date) -> ParsedDue {
            let c = cal.dateComponents([.year, .month, .day], from: date)
            return ParsedDue(components: c, hasTime: false)
        }
        func dayAndTime(_ date: Date, _ time: (Int, Int)) -> ParsedDue {
            var c = cal.dateComponents([.year, .month, .day], from: date)
            c.hour = time.0
            c.minute = time.1
            return ParsedDue(components: c, hasTime: true)
        }
        func fromNow(_ date: Date) -> ParsedDue {
            let c = cal.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            return ParsedDue(components: c, hasTime: true)
        }

        switch input {
        case "now":
            return fromNow(now)
        case "today":
            return dayOnly(now)
        case "tonight":
            return dayAndTime(now, (20, 0))
        case "eod", "end of day":
            return dayAndTime(now, (17, 0))
        case "tomorrow":
            return dayOnly(cal.date(byAdding: .day, value: 1, to: now)!)
        default:
            break
        }

        // Relative: +3d, +2w, +6h
        if let m = input.wholeMatch(of: #/^\+(\d+)([dwh])$/#) {
            let n = Int(m.1)!
            let unit: Calendar.Component = m.2 == "d" ? .day : (m.2 == "w" ? .weekOfYear : .hour)
            let date = cal.date(byAdding: unit, value: n, to: now)!
            return m.2 == "h" ? fromNow(date) : dayOnly(date)
        }

        // Relative: in 3 hours / in 2 days / in 1 week / in 30 minutes
        if let m = input.wholeMatch(of: #/^in (\d+) (minutes?|hours?|days?|weeks?)$/#) {
            let n = Int(m.1)!
            let unitName = String(m.2)
            let unit: Calendar.Component
            if unitName.hasPrefix("minute") { unit = .minute }
            else if unitName.hasPrefix("hour") { unit = .hour }
            else if unitName.hasPrefix("day") { unit = .day }
            else { unit = .weekOfYear }
            let date = cal.date(byAdding: unit, value: n, to: now)!
            return (unit == .minute || unit == .hour) ? fromNow(date) : dayOnly(date)
        }

        // ISO: YYYY-MM-DD[ T]HH:MM?
        if let m = input.wholeMatch(of: #/^(\d{4})-(\d{2})-(\d{2})(?:[ t](\d{1,2}):(\d{2}))?$/#) {
            var c = DateComponents()
            c.year = Int(m.1)!; c.month = Int(m.2)!; c.day = Int(m.3)!
            if let h = m.4, let min = m.5 {
                c.hour = Int(h)!; c.minute = Int(min)!
                return ParsedDue(components: c, hasTime: true)
            }
            return ParsedDue(components: c, hasTime: false)
        }

        // "day at time" / "day time" combos (incl. "next friday at 3pm")
        let words = input.split(separator: " ").map(String.init)
        if words.count >= 2 {
            let dayWordCount = words[0] == "next" && words.count >= 3 ? 2 : 1
            let dayStr = words.prefix(dayWordCount).joined(separator: " ")
            let rest = Array(words.dropFirst(dayWordCount))
            let timeIndex = rest.first == "at" ? 1 : 0
            if timeIndex < rest.count, let time = parseTime(rest[timeIndex]),
               let day = parseDay(dayStr, now: now) {
                return dayAndTime(day, time)
            }
        }

        // Bare weekday
        if let day = parseDay(input, now: now) {
            return dayOnly(day)
        }

        // Bare time: today, or tomorrow if already past
        if let time = parseTime(input) {
            var day = now
            if let todayAtTime = cal.date(bySettingHour: time.0, minute: time.1, second: 0, of: now),
               todayAtTime < now {
                day = cal.date(byAdding: .day, value: 1, to: now)!
            }
            return dayAndTime(day, time)
        }

        return nil
    }

    private static func parseDay(_ word: String, now: Date) -> Date? {
        let cal = Calendar.current
        switch word {
        case "today": return now
        case "tomorrow": return cal.date(byAdding: .day, value: 1, to: now)
        default: break
        }
        var target = word
        if target.hasPrefix("next ") { target = String(target.dropFirst(5)) }
        guard let weekday = weekdays[target] else { return nil }
        let current = cal.component(.weekday, from: now)
        var delta = (weekday - current + 7) % 7
        if delta == 0 { delta = 7 } // "friday" means the upcoming one
        return cal.date(byAdding: .day, value: delta, to: now)
    }

    private static func parseTime(_ s: String) -> (Int, Int)? {
        if let m = s.wholeMatch(of: #/^(\d{1,2})(?::(\d{2}))?\s*(am|pm)$/#) {
            var h = Int(m.1)!
            let min = m.2.map { Int($0)! } ?? 0
            if h < 1 || h > 12 || min > 59 { return nil }
            if m.3 == "pm" && h != 12 { h += 12 }
            if m.3 == "am" && h == 12 { h = 0 }
            return (h, min)
        }
        if let m = s.wholeMatch(of: #/^(\d{1,2}):(\d{2})$/#) {
            let h = Int(m.1)!, min = Int(m.2)!
            guard h < 24, min < 60 else { return nil }
            return (h, min)
        }
        return nil
    }
}

/// Parses a priority value: none|low|medium|high or a raw EventKit number (0–9).
func parsePriority(_ raw: String) throws -> Int {
    switch raw.lowercased() {
    case "none", "0": return 0
    case "high", "1": return 1
    case "medium", "med", "5": return 5
    case "low", "9": return 9
    default: throw CLIError.invalidInput("invalid priority '\(raw)' (use none|low|medium|high)")
    }
}

func priorityName(_ p: Int) -> String {
    switch p {
    case 1...4: return "high"
    case 5: return "medium"
    case 6...9: return "low"
    default: return "none"
    }
}
