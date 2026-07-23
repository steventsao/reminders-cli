import Foundation

let argv = Array(CommandLine.arguments.dropFirst())

do {
    try await Commands.run(argv)
} catch let error as CLIError {
    FileHandle.standardError.write(Data("error: \(error)\n".utf8))
    exit(1)
} catch let error as StoreError {
    FileHandle.standardError.write(Data("error: \(error)\n".utf8))
    exit(1)
} catch {
    FileHandle.standardError.write(Data("error: \(error.localizedDescription)\n".utf8))
    exit(1)
}
