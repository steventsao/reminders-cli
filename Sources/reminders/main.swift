import Foundation

let argv = Array(CommandLine.arguments.dropFirst())

/// JSON mode follows the same rules as command output: --json / REMINDERS_JSON=1 /
/// REMINDERS_OUTPUT=json opt in; human-readable is the default.
func wantsJSONOutput() -> Bool {
    var flags = Set<String>()
    var output: String?
    for (i, arg) in argv.enumerated() {
        if arg == "--json" || arg == "--plain" { flags.insert(String(arg.dropFirst(2))) }
        if arg == "-o", i + 1 < argv.count { output = argv[i + 1] }
        if arg.hasPrefix("--output=") { output = String(arg.dropFirst("--output=".count)) }
    }
    return Arguments.wantsJSON(flags: flags, output: output)
}

func emitError(code: String, message: String, detail: String? = nil) {
    let line = wantsJSONOutput() ? errorJSON(code: code, message: message, detail: detail) : "error: \(message)"
    FileHandle.standardError.write(Data((line + "\n").utf8))
}

do {
    try await Commands.run(argv)
} catch let error as CLIError {
    emitError(code: error.code, message: error.description)
    exit(2) // bad arguments / usage, mirroring herdr's convention
} catch let error as StoreError {
    emitError(code: error.code, message: error.description, detail: error.detail)
    exit(1)
} catch {
    emitError(code: "internal", message: error.localizedDescription)
    exit(1)
}
