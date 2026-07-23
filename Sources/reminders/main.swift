import Foundation

let argv = Array(CommandLine.arguments.dropFirst())

/// Agent-native errors: JSON on stderr when the consumer is a pipe or --json was passed.
func emitError(_ message: String) {
    var flags = Set<String>()
    var output: String?
    for (i, arg) in argv.enumerated() {
        if arg == "--json" || arg == "--plain" { flags.insert(String(arg.dropFirst(2))) }
        if arg == "-o", i + 1 < argv.count { output = argv[i + 1] }
        if arg.hasPrefix("--output=") { output = String(arg.dropFirst("--output=".count)) }
    }
    if Arguments.wantsJSON(flags: flags, output: output) {
        let escaped = message
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
        FileHandle.standardError.write(Data("{\"error\": \"\(escaped)\"}\n".utf8))
    } else {
        FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    }
}

do {
    try await Commands.run(argv)
} catch let error as CLIError {
    emitError(error.description)
    exit(1)
} catch let error as StoreError {
    emitError(error.description)
    exit(1)
} catch {
    emitError(error.localizedDescription)
    exit(1)
}
