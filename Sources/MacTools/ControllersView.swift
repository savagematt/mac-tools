import Controllers
import SwiftUI

struct ControllersView: View {
    @ObservedObject var model: ControllersModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Controllers").font(.title2.weight(.semibold))
                Text("When a controller has been used with another machine, re-pairing forgets it here and pairs again, retrying until it stays connected. Have only one controller in pairing mode at a time.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let message = model.message { status(message) }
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

    private func status(_ message: String) -> some View {
        HStack(spacing: 10) {
            if model.current != nil {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: model.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(model.ok ? Theme.shrank : Theme.grew)
            }
            Text(message).font(.title3).fixedSize(horizontal: false, vertical: true)
            Spacer()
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
