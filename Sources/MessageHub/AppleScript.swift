import Foundation

enum AppleScript {
    /// Spustí AppleScript cez /usr/bin/osascript. Argumenty sa odovzdajú ako `argv`
    /// (žiadne vkladanie textu do zdrojáku skriptu → žiadne injection problémy).
    static func run(_ source: String, args: [String] = []) -> Result<String, Error> {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", source] + args
        let out = Pipe()
        let err = Pipe()
        p.standardOutput = out
        p.standardError = err
        do {
            try p.run()
        } catch {
            return .failure(error)
        }
        let outData = out.fileHandleForReading.readDataToEndOfFile()
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let o = String(data: outData, encoding: .utf8) ?? ""
        let e = String(data: errData, encoding: .utf8) ?? ""
        if p.terminationStatus != 0 {
            let msg = e.trimmed.isEmpty ? "osascript skončil s chybou \(p.terminationStatus)" : e.trimmed
            return .failure(HubError(message: msg))
        }
        return .success(o.trimmingCharacters(in: .newlines))
    }
}
