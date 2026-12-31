import Controllers
import SwiftUI

struct ControllersView: View {
    @ObservedObject var model: ControllersModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Controllers").font(.title2.weight(.semibold))
                    Spacer()
                    refreshButton
                }
                Text("When a controller has been used with another machine, **Re-pair** forgets its old entry here, if there is one, and pairs again until it stays connected. **Forget** only forgets it. Both keep retrying until it works or you press Stop. It works by pressing the buttons in System Settings, and may move the pointer for a moment, so leave its window alone meanwhile. Have only one controller in pairing mode at a time.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let message = model.message { status(message) }
                if model.needsPermission && SettingsClicker.addedByHand {
                    PermissionSteps(page: SettingsClicker.permissionPage, open: model.askForPermission)
                }
                if !model.log.isEmpty { log }
                if model.controllers.isEmpty {
                    Text("No controllers yet. Pair one in System Settings the first time, and it will be listed here from then on. If it isn’t, press Refresh.")
                        .foregroundStyle(.secondary)
                }
                ForEach(model.controllers) { c in
                    row(c)
                    Divider()
                }
            }
            .padding(30)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .onAppear(perform: model.refresh)
        // Such as on coming back from pairing one in System Settings.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.refresh() }
    }

    private var refreshButton: some View {
        Button(action: model.refresh) {
            if model.refreshing {
                HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Refreshing…") }
            } else {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
        }
        .disabled(model.refreshing || model.current != nil)
        .help("Look for controllers paired since this list was read")
    }

    private var log: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Log").font(.headline)
                Spacer()
                Button("Show log files", action: model.showLogs).controlSize(.small)
                Button("Copy log") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(model.log.map(\.line).joined(separator: "\n"), forType: .string)
                }
                .controlSize(.small)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(model.log) { l in
                            Text(l.line).font(.system(.caption, design: .monospaced))
                                .fixedSize(horizontal: false, vertical: true).id(l.id)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                }
                .onChange(of: model.log.count) { _, n in proxy.scrollTo(n - 1, anchor: .bottom) }
            }
            .frame(height: 260)
            .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private func status(_ message: String) -> some View {
        HStack(spacing: 10) {
            if model.current != nil {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: model.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(model.ok ? Theme.shrank : Theme.grew)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(message).font(.title3).fixedSize(horizontal: false, vertical: true)
                if model.needsPermission && !SettingsClicker.addedByHand {
                    Text("Switch on MacTools in the list. If it’s already on, remove it with − and add it again with +.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            if model.needsPermission && !SettingsClicker.addedByHand { Button("Open settings", action: model.askForPermission) }
            if model.current != nil { Button("Stop", action: model.stop) }
        }
        .padding(14)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }

    private func row(_ c: Controller) -> some View {
        let paired = model.paired.contains(c.address)
        return HStack(spacing: 14) {
            Image(systemName: "gamecontroller.fill").font(.system(size: 22)).foregroundStyle(.secondary).frame(width: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(c.name).font(.headline)
                Text(paired ? "Paired with this Mac" : "Not paired").font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Group {
                Button("Forget") { model.repair(c, goal: .forgotten) }
                Button("Re-pair") { model.repair(c, goal: .paired) }
            }
            .disabled(model.current != nil)
        }
        .contentShape(Rectangle())
        .contextMenu {
            if !paired { Button("Remove from this list") { model.removeFromList(c) }.disabled(model.current != nil) }
        }
    }
}
