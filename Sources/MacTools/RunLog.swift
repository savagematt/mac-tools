// A file for each time a controller is forgotten or re-paired, to work out afterwards what macOS did. Written line
// by line, so that a crash loses nothing.
import Controllers
import Foundation

final class RunLog {
    /// Install.command points this at the checkout it was run from.
    static var folder: URL {
        if let path = UserDefaults.standard.string(forKey: "logFolder"), !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/MacTools")
    }

    let url: URL
    private let start = Date()
    private let file: FileHandle?

    init(_ controller: Controller, _ goal: Goal) {
        let name = String(controller.name.map { $0.isLetter || $0.isNumber ? $0 : "-" })
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyy-MM-dd-HHmmss"
        url = Self.folder.appendingPathComponent("controllers-\(stamp.string(from: start))-\(name).log")
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: url.path, contents: nil)
        file = try? FileHandle(forWritingTo: url)
        if file == nil { NSLog("MacTools: couldn't write \(url.path)") }
        let built = Bundle.main.executableURL.flatMap {
            try? FileManager.default.attributesOfItem(atPath: $0.path)[.modificationDate] as? Date
        }
        write("macOS \(ProcessInfo.processInfo.operatingSystemVersionString), MacTools built \(built.map { "\($0)" } ?? "?")")
        write("Started \(start), to be \(goal): \(controller.name) \(controller.address)")
        write("Allowed to control: \(SettingsClicker.access)")
        Self.removeOld()
    }

    func add(_ event: RepairEvent) {
        switch event {
        case .status(let s): write("[shown] " + s)
        case .log(let s): write(s)
        }
    }

    private func write(_ text: String) {
        let line = String(format: "%8.2f  ", Date().timeIntervalSince(start)) + text + "\n"
        try? file?.write(contentsOf: Data(line.utf8))
    }

    /// Adds what the Bluetooth service itself logged about pairing. Takes some seconds.
    func finish(_ outcome: RepairOutcome) {
        write((outcome.ok ? "WORKED: " : "ENDED: ") + outcome.message)
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH:mm:ss"
        // The end of a long run is what matters.
        let from = max(start, Date().addingTimeInterval(-600))
        let words = ["pair", "bond", "forget", "encrypt", "LTK", "disconnect", "MacTools"]
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        p.arguments = ["show", "--style", "compact", "--info", "--start", format.string(from: from), "--predicate",
                       "process == \"bluetoothd\" AND (" + words.map { "eventMessage CONTAINS[c] \"\($0)\"" }.joined(separator: " OR ") + ")"]
        p.standardOutput = out
        p.standardError = out
        write("--- bluetoothd, from \(format.string(from: from))")
        guard (try? p.run()) != nil else { return write("couldn't run log") }
        DispatchQueue.global().asyncAfter(deadline: .now() + 60) { if p.isRunning { p.terminate() } }
        var left = 5_000_000
        while case let data = out.fileHandleForReading.availableData, !data.isEmpty {
            if left > 0 { try? file?.write(contentsOf: data.prefix(left)) }
            left -= data.count
        }
        p.waitUntilExit()
        write("--- end, log status \(p.terminationStatus)\(left < 0 ? ", cut short" : "")")
    }

    /// Keeps the newest 50.
    private static func removeOld() {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for f in files.filter({ $0.hasPrefix("controllers-") && $0.hasSuffix(".log") }).sorted().dropLast(50) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(f))
        }
    }
}
