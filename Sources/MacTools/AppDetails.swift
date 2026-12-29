// What is behind a name in the mic log: its program file, who signed it and
// the processes running it.
import AppKit
import CoreAudio
import MicHistory
import Security
import SwiftUI

struct RunningProcess: Identifiable {
    let id: pid_t
    let user: String
    let parent: String
    let started: Date
    /// Nil where macOS won't say, as for other users' processes.
    let memory: UInt64?
    let cpuSeconds: Double?
}

struct AppDetails {
    let app: String
    var path: String?
    var created: Date?
    var modified: Date?
    var version: String?
    var identifier: String?
    var signer: String?
    var processes: [RunningProcess] = []
    /// About the mic, while the app is recording.
    var micNote: String?

    /// `path` is the program last seen recording under this name, if that was noted.
    static func load(_ app: String, path noted: String?) -> AppDetails {
        var d = AppDetails(app: app)
        let recorders = recordingPids().filter { appName($0) == app }
        let all = allPids()
        d.path = recorders.first.flatMap(executablePath) ?? noted
            ?? all.first { appName($0) == app }.flatMap(executablePath)
        if let path = d.path {
            let file = try? FileManager.default.attributesOfItem(atPath: path)
            d.created = file?[.creationDate] as? Date
            d.modified = file?[.modificationDate] as? Date
            d.readSignature(path)
            d.processes = all.filter { executablePath($0) == path }.compactMap(runningProcess)
        }
        if !recorders.isEmpty { d.micNote = Self.micNote(recorders) }
        return d
    }

    private static func micNote(_ pids: [pid_t]) -> String {
        let objects = ids(sys, kAudioHardwarePropertyProcessObjectList)
            .filter { pids.contains(pid_t(bitPattern: u32($0, kAudioProcessPropertyPID))) }
        let mics = Set(objects.flatMap { ids($0, kAudioProcessPropertyDevices, inputScope) }.map(name)).sorted()
        if !mics.isEmpty { return "Using \(mics.joined(separator: ", "))." }
        let anyOn = devices().contains { channels($0, inputScope) > 0 && u32($0, kAudioDevicePropertyDeviceIsRunningSomewhere) != 0 }
        return anyOn
            ? "macOS doesn’t say which mic it’s using, if any."
            : "Not using a mic: they’re all off. It’s probably reading the sound this Mac is playing."
    }

    private mutating func readSignature(_ path: String) {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess, let code else { return }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let info = info as? [String: Any] else { return }
        identifier = info[kSecCodeInfoIdentifier as String] as? String
        let plist = info[kSecCodeInfoPList as String] as? [String: Any]
        version = plist?["CFBundleShortVersionString"] as? String

        // Skipping resources keeps this quick for big apps; the program itself is checked.
        let flags = SecCSFlags(rawValue: kSecCSDoNotValidateResources)
        let status = SecStaticCodeCheckValidity(code, flags, nil)
        guard status == errSecSuccess else {
            signer = status == errSecCSUnsigned ? "Not signed" : "Signature doesn’t check out (error \(status))"
            return
        }
        var apple: SecRequirement?
        SecRequirementCreateWithString("anchor apple" as CFString, [], &apple)
        if let apple, SecStaticCodeCheckValidity(code, flags, apple) == errSecSuccess {
            signer = "Apple, as part of macOS"
        } else if let first = (info[kSecCodeInfoCertificates as String] as? [SecCertificate])?.first {
            signer = SecCertificateCopySubjectSummary(first) as String?
        } else {
            signer = "Ad hoc: no developer named"
        }
    }
}

func searchURL(_ app: String) -> URL {
    var c = URLComponents(string: "https://www.google.com/search")!
    c.queryItems = [URLQueryItem(name: "q", value: searchText(app))]
    // URLComponents leaves "+" alone, which a search engine reads as a space.
    c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
    return c.url!
}

func searchText(_ app: String) -> String { "\(app) MacOS" }

// MARK: - Processes

func executablePath(_ pid: pid_t) -> String? {
    var buf = [CChar](repeating: 0, count: 4096)
    return proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 ? String(cString: buf) : nil
}

private func recordingPids() -> [pid_t] {
    ids(sys, kAudioHardwarePropertyProcessObjectList)
        .filter { u32($0, kAudioProcessPropertyIsRunningInput) != 0 }
        .map { pid_t(bitPattern: u32($0, kAudioProcessPropertyPID)) }
}

private func allPids() -> [pid_t] {
    // Room for processes that start in between.
    var pids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 100)
    let n = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
    return pids.prefix(Int(max(n, 0))).filter { $0 > 0 }.sorted()
}

private func runningProcess(_ pid: pid_t) -> RunningProcess? {
    // sysctl, as proc_pidinfo doesn't answer for other users' processes.
    var mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid], info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride
    guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
    let start = info.kp_proc.p_starttime, uid = info.kp_eproc.e_ucred.cr_uid, parent = info.kp_eproc.e_ppid
    var usage = rusage_info_v2()
    let known = withUnsafeMutablePointer(to: &usage) {
        $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
    } == 0
    // CPU times are in Mach ticks.
    var base = mach_timebase_info_data_t()
    mach_timebase_info(&base)
    let ticks = Double(usage.ri_user_time + usage.ri_system_time)
    return RunningProcess(
        id: pid,
        user: getpwuid(uid).map { String(cString: $0.pointee.pw_name) } ?? "user \(uid)",
        parent: executablePath(parent).map { "\(($0 as NSString).lastPathComponent) (\(parent))" } ?? "\(parent)",
        started: Date(timeIntervalSince1970: Double(start.tv_sec)),
        memory: known ? usage.ri_phys_footprint : nil,
        cpuSeconds: known ? ticks * Double(base.numer) / Double(base.denom) / 1e9 : nil)
}

// MARK: - Views

/// Opens the details of an app in the log.
struct AppInfoButton: View {
    let app: String
    let path: String?
    @State private var shown = false

    var body: some View {
        Button { shown = true } label: { Image(systemName: "info.circle") }
            .buttonStyle(.borderless)
            .help("About \(app)")
            .accessibilityLabel("About \(app)")
            .popover(isPresented: $shown) { AppDetailsLoader(app: app, path: path) }
    }
}

private struct AppDetailsLoader: View {
    let app: String
    let path: String?
    @State private var details: AppDetails?

    var body: some View {
        Group {
            if let details { AppDetailsView(details: details) } else { ProgressView().controlSize(.small).padding(40) }
        }
        .task {
            let (app, path) = (app, path)
            // Checking a signature can take a moment.
            details = await Task.detached { AppDetails.load(app, path: path) }.value
        }
    }
}

struct AppDetailsView: View {
    let details: AppDetails

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(details.app).font(.title3.weight(.semibold))
            if let note = details.micNote { Text(note).fixedSize(horizontal: false, vertical: true) }
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 6) {
                line("Program", details.path ?? "Not known. It isn’t running, and its path wasn’t recorded.")
                if let s = details.signer { line("Signed by", s) }
                if let i = details.identifier { line("Identifier", i) }
                if let v = details.version { line("Version", v) }
                if let d = details.created { line("File created", format(d)) }
                if let d = details.modified { line("File modified", format(d)) }
                if details.path != nil && details.processes.isEmpty { line("Process", "Not running now") }
                ForEach(details.processes.prefix(5)) { p in
                    line("Process \(p.id)", describe(p))
                }
                if details.processes.count > 5 { line("", "and \(details.processes.count - 5) more") }
            }
            .textSelection(.enabled)
            HStack {
                Button("Search for “\(searchText(details.app))”") { NSWorkspace.shared.open(searchURL(details.app)) }
                if let path = details.path {
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                    }
                }
            }
        }
        .padding(18)
        .frame(width: 520, alignment: .leading)
    }

    private func line(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            Text(value).monospacedDigit().fixedSize(horizontal: false, vertical: true)
        }
    }

    private func format(_ d: Date) -> String { d.formatted(date: .abbreviated, time: .shortened) }

    private func describe(_ p: RunningProcess) -> String {
        var parts = ["Started \(format(p.started)) by \(p.parent), as \(p.user)"]
        if let m = p.memory { parts.append("\(ByteCountFormatter.string(fromByteCount: Int64(m), countStyle: .memory)) of memory") }
        if let c = p.cpuSeconds { parts.append("\(duration(c)) of CPU time") }
        return parts.joined(separator: ", ")
    }
}
