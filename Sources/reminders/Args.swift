import Foundation

enum CLIError: Error, CustomStringConvertible {
    case usage(String)
    case unknownFlag(String)
    case missingValue(String)
    case invalidInput(String)

    var description: String {
        switch self {
        case .usage(let msg): return msg
        case .unknownFlag(let f): return "unknown flag: \(f)"
        case .missingValue(let f): return "flag \(f) requires a value"
        case .invalidInput(let msg): return msg
        }
    }

    /// Stable machine-readable code for JSON error envelopes.
    var code: String {
        switch self {
        case .usage: return "usage"
        case .unknownFlag: return "unknown_flag"
        case .missingValue: return "missing_value"
        case .invalidInput: return "invalid_input"
        }
    }
}

/// Minimal hand-rolled argument parser: positionals, `--flag value`, `--flag=value`, bool flags, short aliases.
struct Arguments {
    var positional: [String] = []
    var values: [String: String] = [:]
    var flags: Set<String> = []

    static let valueFlags: Set<String> = [
        "list", "due", "priority", "notes", "url", "days", "output", "title",
        "repeat", "location", "radius", "start", "tag",
    ]
    static let boolFlags: Set<String> = [
        "json", "plain", "completed", "all", "force", "no-color", "help", "version", "on-leave",
    ]
    static let shorts: [String: String] = [
        "l": "list", "d": "due", "p": "priority", "o": "output", "f": "force", "n": "notes",
        "r": "repeat",
    ]

    static func parse(_ tokens: [String]) throws -> Arguments {
        var args = Arguments()
        var i = 0
        while i < tokens.count {
            let tok = tokens[i]
            if tok.hasPrefix("--") {
                var name = String(tok.dropFirst(2))
                if let eq = name.firstIndex(of: "=") {
                    let value = String(name[name.index(after: eq)...])
                    name = String(name[..<eq])
                    try checkLong(name)
                    args.values[name] = value
                } else if valueFlags.contains(name) {
                    guard i + 1 < tokens.count else { throw CLIError.missingValue("--\(name)") }
                    i += 1
                    args.values[name] = tokens[i]
                } else if boolFlags.contains(name) {
                    args.flags.insert(name)
                } else {
                    throw CLIError.unknownFlag("--\(name)")
                }
            } else if tok.hasPrefix("-"), tok.count > 1 {
                let name = String(tok.dropFirst(1))
                guard let long = shorts[name] else { throw CLIError.unknownFlag("-\(name)") }
                if valueFlags.contains(long) {
                    guard i + 1 < tokens.count else { throw CLIError.missingValue("-\(name)") }
                    i += 1
                    args.values[long] = tokens[i]
                } else {
                    args.flags.insert(long)
                }
            } else {
                args.positional.append(tok)
            }
            i += 1
        }
        return args
    }

    private static func checkLong(_ name: String) throws {
        guard valueFlags.contains(name) || boolFlags.contains(name) else {
            throw CLIError.unknownFlag("--\(name)")
        }
    }

    func value(_ key: String) -> String? { values[key] }

    func has(_ key: String) -> Bool { flags.contains(key) }

    /// Output mode: human-readable by default (even when piped). JSON is opt-in via
    /// --json/-o json, REMINDERS_JSON=1, or REMINDERS_OUTPUT=json. --plain/-o plain
    /// forces text and beats everything.
    var wantsJSON: Bool {
        Arguments.wantsJSON(flags: flags, output: values["output"])
    }

    static func wantsJSON(flags: Set<String>, output: String?) -> Bool {
        if flags.contains("plain") || output == "plain" || output == "text" || output == "table" { return false }
        if flags.contains("json") || output == "json" { return true }
        let env = ProcessInfo.processInfo.environment
        if let v = env["REMINDERS_OUTPUT"]?.lowercased() { return v == "json" }
        if let v = env["REMINDERS_JSON"] { return v == "1" || v.lowercased() == "true" }
        return false
    }
}
