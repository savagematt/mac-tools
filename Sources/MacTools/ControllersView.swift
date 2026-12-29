import Controllers
import SwiftUI

struct ControllersView: View {
    @ObservedObject var model: ControllersModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Controllers").font(.title2.weight(.semibold))
                Text("When a controller has been used with another machine, re-pairing forgets it here and pairs again. It keeps retrying until the controller stays connected or you press Stop. Forgetting is done by pressing the buttons in System Settings, so leave its window alone meanwhile. Have only one controller in pairing mode at a time.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let message = model.message { status(message) }
                if !model.log.isEmpty { log }
                if model.controllers.isEmpty {
                    Text("No controllers yet. Pair one in System Settings the first time, and it will be listed here from then on.")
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
        .onAppear(perform: model.reload)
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
                if model.needsPermission {
                    Text(SettingsClicker.addedByHand
                         ? "1. Press + under the list, then MacTools under Recently Requested. If it isn't there, press Choose App… and pick it from \(Bundle.main.bundleURL.deletingLastPathComponent().path).\n2. Press Choose Apps, add System Settings, and set it to At Any Time. Not Override System Protections: that allows far more than MacTools needs."
                         : "Switch on MacTools in the list. If it's already on, remove it with − and add it again with +.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            if model.needsPermission { VStack {
                    Button("Open settings", action: model.askForPermission)
                    Button("Show MacTools in Finder", action: model.showApp)
                }
            }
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
            Button("Forget and re-pair") { model.repair(c) }.disabled(model.current != nil)
        }
        .contentShape(Rectangle())
        .contextMenu {
            if !paired { Button("Remove from this list") { model.removeFromList(c) }.disabled(model.current != nil) }
        }
    }
}
