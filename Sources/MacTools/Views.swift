import AppKit
import DiskHistCore
import SwiftUI

enum Page: String, CaseIterable, Identifiable {
    case headphones = "Headphones", disk = "Disk", cleanup = "Cleanup", moonlight = "Moonlight", settings = "Settings"
    var id: Self { self }
    var symbol: String {
        switch self {
        case .headphones: "headphones"
        case .disk: "internaldrive"
        case .cleanup: "trash"
        case .moonlight: "gamecontroller"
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

    var body: some View {
        NavigationSplitView {
            List(Page.allCases, selection: Binding(get: { navigation.page }, set: { navigation.page = $0 ?? navigation.page })) {
                Label($0.rawValue, systemImage: $0.symbol).tag($0)
            }
            .navigationSplitViewColumnWidth(180)
        } detail: {
            PageView(page: navigation.page, headphones: headphones, disk: disk, moonlight: moonlight)
        }
        .frame(minWidth: 940, minHeight: 620)
    }
}

struct PageView: View {
    let page: Page
    let headphones: HeadphonesModel
    let disk: DiskModel
    let moonlight: MoonlightModel

    var body: some View {
        switch page {
        case .headphones: HeadphonesView(model: headphones)
        case .disk: DiskView(model: disk)
        case .cleanup: CleanupView(model: disk)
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
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
