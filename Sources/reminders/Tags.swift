import EventKit
import Foundation

/// Derived, read-only tag extraction.
///
/// Reminders renders an assigned tag inline in the title, so EventKit titles
/// already contain tags — we just parse them out. Strict rule (validated to
/// produce zero false positives on real stores): `#` at start-of-title or
/// preceded by whitespace, first tag char must be a letter. Title only, never
/// notes (street numbers like "#5890" live there). This rejects URL fragments
/// (`context.html#anchor`) and numeric refs (`pick #1`).
private let tagRegex = #/(^|\s)#([A-Za-z][A-Za-z0-9_]*)/#

func extractTags(from title: String) -> [String] {
    title.matches(of: tagRegex).map { String($0.2) }
}

func reminderTags(_ r: EKReminder) -> [String] {
    extractTags(from: r.title ?? "")
}
