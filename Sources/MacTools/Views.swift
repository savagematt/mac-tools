import AppKit
import DiskHistCore
import Moonlight
import SwiftUI

enum Page: String, CaseIterable, Identifiable {
    case headphones = "Headphones", disk = "Disk", cleanup = "Cleanup", controllers = "Controllers", moonlight = "Moonlight", settings = "Settings"
    var id: Self { self }
    var symbol: String {
        switch self {
        case .headphones: "headphones"
        case .disk: "internaldrive"
        case .cleanup: "trash"
        case .controllers: "gamecontroller"
        case .moonlight: "moon"
        case .settings: "gearshape"
        }
    }
}

final class Navigation: ObservableObject {
    @Published var page = Page.headphones
}

struct RootView: View {
    @ObservedObject var navigation: Navigation
    let headphones: HeadphonesModel
    let disk: DiskModel
    let moonlight: MoonlightModel
    let controllers: ControllersModel

    var body: some View {
        NavigationSplitView {
            List(Page.allCases, selection: Binding(get: { navigation.page }, set: { navigation.page = $0 ?? navigation.page })) {
                Label($0.rawValue, systemImage: $0.symbol).tag($0)
            }
            .navigationSplitViewColumnWidth(180)
        } detail: {
            PageView(page: navigation.page, headphones: headphones, disk: disk, moonlight: moonlight,
                     controllers: controllers)
        }
        .frame(minWidth: 940, minHeight: 620)
    }
}

struct PageView: View {
    let page: Page
    let headphones: HeadphonesModel
    let disk: DiskModel
    let moonlight: MoonlightModel
    let controllers: ControllersModel

    var body: some View {
        switch page {
        case .headphones: HeadphonesView(model: headphones)
        case .disk: DiskView(model: disk)
        case .cleanup: CleanupView(model: disk)
        case .controllers: ControllersView(model: controllers)
        case .moonlight: MoonlightView(model: moonlight)
        case .settings: SettingsView(headphones: headphones, disk: disk)
        }
    }
}

struct HeadphonesView: View {
    @ObservedObject var model: HeadphonesModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Image(systemName: model.headset?.callMode == true ? "phone.fill" : "headphones")
                    .font(.system(size: 28)).frame(width: 40)
                    .foregroundStyle(model.headset?.callMode == true ? Theme.grew : Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.headset.map { "\($0.name): \($0.mode)" } ?? "No Bluetooth headphones connected")
                        .font(.title3.weight(.semibold))
                    Text("Default mic: \(model.defaultMic). " + (model.listeners.isEmpty
                        ? "Nothing is recording."
                        : "Recording: " + model.listeners.map { $0.app + ($0.bluetooth ? " (headphone mic)" : "") }.joined(separator: ", ")))
                        .foregroundStyle(.secondary)
                    if let message = model.message { Text(message).foregroundStyle(.secondary) }
                }
                Spacer()
                Button("Force out of call mode", action: model.fix)
                    .disabled(model.headset?.callMode != true)
            }
            Toggle("Keep Bluetooth mics off the default input", isOn: $model.guardOn)
                .toggleStyle(.switch).controlSize(.small)
            Divider()
            HistoryView(history: model.history, live: Set(model.listeners.map(\.app)))
        }
        .padding(20)
    }
}

struct MoonlightView: View {
    @ObservedObject var model: MoonlightModel

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                RadioSection(model: model)
                Divider()
                ConnectionSection(model: model)
                Divider()
                bumpSection
            }
            .padding(30)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
    }

    private var bumpSection: some View {
        VStack(spacing: 14) {
            Image(systemName: "gamecontroller").font(.system(size: 44)).foregroundStyle(.secondary)
            Text("Moonlight hanging on launch?").font(.title2.weight(.semibold))
            Text("This quits Moonlight and restarts macOS's game controller services, which can get stuck\non a virtual controller. Turn the Xbox controller off first. macOS will ask for your password.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
            Toggle("Reopen Moonlight afterwards", isOn: $model.reopen)
            Button(action: model.bump) { Text("Bump Moonlight").frame(minWidth: 140) }
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                .disabled(model.running)
            HStack(spacing: 6) {
                if model.running { ProgressView().controlSize(.small) }
                if let message = model.message {
                    if !model.running {
                        Image(systemName: model.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(model.ok ? Theme.shrank : Theme.grew)
                    }
                    Text(message).multilineTextAlignment(.center)
                }
            }
            .frame(minHeight: 36)
        }
    }
}

struct RadioSection: View {
    @ObservedObject var model: MoonlightModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("AirDrop radio").font(.title3.weight(.semibold))
                Spacer()
                if let up = model.radioUp {
                    if model.switchingRadio { ProgressView().controlSize(.small) }
                    Label(up ? "On" : "Off", systemImage: up ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(up ? Theme.grew : Theme.shrank)
                    Button(up ? "Turn off" : "Turn on") { model.setRadio(up: !up) }
                        .disabled(model.switchingRadio)
                } else {
                    Text("Not on this Mac").foregroundStyle(.secondary)
                }
            }
            Text("While on, it causes dropped frames when streaming over Wi-Fi. AirDrop, and maybe some Handoff features, don’t work while it’s off. macOS can turn it back on by itself.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if model.radioUp != nil { automatic }
            if let failure = model.radioFailure { Text(failure).foregroundStyle(Theme.grew) }
        }
    }

    @ViewBuilder private var automatic: some View {
        if model.radioRuleInstalled {
            HStack {
                Picker("Switch off after", selection: $model.offAfterMinutes) {
                    Text("Never").tag(0)
                    ForEach([5, 10, 30, 60], id: \.self) { Text("\($0) minutes").tag($0) }
                }
                .fixedSize()
                if let at = model.offAt {
                    Text("Off at \(at.formatted(date: .omitted, time: .shortened))").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Remove permission") { model.allowAutoOff(false) }.disabled(model.switchingRadio)
            }
            if model.offAfterMinutes > 0 {
                Text("While Moonlight is open it’s switched off straight away.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        } else {
            Button("Switch it off automatically…") { model.allowAutoOff(true) }.disabled(model.switchingRadio)
            Text("Asks for your password once, to let your account switch this radio on and off without it from then on. It allows nothing else.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}


struct ConnectionSection: View {
    @ObservedObject var model: MoonlightModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Stream stuttering?").font(.title3.weight(.semibold))
                Spacer()
                Button("Check connection", action: model.checkConnection).disabled(model.checkStarted != nil)
            }
            Text("Takes about \(checkSeconds) seconds, best done while streaming. It pings your router and 1.1.1.1 on the internet.")
                .font(.callout).foregroundStyle(.secondary)
            if let started = model.checkStarted {
                TimelineView(.periodic(from: started, by: 0.5)) { context in
                    ProgressView(value: min(context.date.timeIntervalSince(started) / Double(checkSeconds), 1))
                }
            }
            if let report = model.report {
                Text(report.verdict).font(.headline)
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                    ForEach(report.lines, id: \.label) { line in
                        GridRow {
                            Text(line.label).foregroundStyle(.secondary)
                            HStack(spacing: 5) {
                                if line.bad { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.grew) }
                                Text(line.value).monospacedDigit()
                            }
                        }
                    }
                }
                ForEach(report.advice, id: \.self) {
                    Text($0).fixedSize(horizontal: false, vertical: true)
                }
                Text("Checked at \(model.reportDate.formatted(date: .omitted, time: .shortened))")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct SettingsView: View {
    @ObservedObject var headphones: HeadphonesModel
    let disk: DiskModel
    @State private var login = LoginItem.enabled
    @State private var access = hasFullDiskAccess()
    @State private var error: String?
    @AppStorage("dailyScans") private var dailyScans = true

    var body: some View {
        Form {
            Section("General") {
                Toggle("Start MacTools at login", isOn: Binding(get: { login }, set: { on in
                    do {
                        try LoginItem.set(on)
                        error = nil
                    } catch {
                        self.error = "Couldn't change the login item: \(error.localizedDescription)"
                    }
                    login = LoginItem.enabled
                }))
                if let error { Text(error).foregroundStyle(Theme.grew) }
                Text("Mic history, the guard and daily disk scans only work while MacTools is running.")
                    .foregroundStyle(.secondary)
            }
            Section("Headphones") {
                Toggle("Keep Bluetooth mics off the default input", isOn: $headphones.guardOn)
                Text("Turn this off to use the headphone mic as the Mac's input.").foregroundStyle(.secondary)
            }
            Section("Disk") {
                Toggle("Scan every day", isOn: $dailyScans)
                LabeledContent("Full Disk Access") {
                    HStack {
                        Text(access ? "Granted" : "Not granted: daily scans are waiting for it")
                        Button("Open settings…", action: openFullDiskAccess)
                    }
                }
                Button("Show saved data in Finder") {
                    NSWorkspace.shared.open(disk.settings.store.dir.deletingLastPathComponent())
                }
            }
        }
        .formStyle(.grouped)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            login = LoginItem.enabled
            access = hasFullDiskAccess()
        }
    }
}
