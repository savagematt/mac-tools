// How to allow MacTools to control System Settings on macOS 27.3 and later, where
// apps can't ask with a dialog of their own. The pictures are of the real windows.
import SwiftUI

struct PermissionSteps: View {
    let page: String
    /// The path of a part of System Settings still to be allowed, once the rest is.
    var extra: String?
    let open: () -> Void
    var picture: (String) -> NSImage? = { Bundle.main.image(forResource: $0) }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            if let extra { extraSteps(extra) } else { firstSteps }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder private var firstSteps: some View {
        step(1, "Open **\(page)** in System Settings.") {
            Button("Open the page", action: open)
        }
        step(2, "Press **+** at the bottom of the list. In the menu, under **Recently Requested**, choose **MacTools**.") {
            image("permission-list")
            note("Not in the menu? Press **Choose App…** and pick MacTools from your Applications folder.")
        }
        step(3, "Press **Choose Apps**.") {
            image("permission-choose")
            Label("Don’t press **Override System Protections**. It gives MacTools your whole Mac, which it doesn’t need. If you see a red warning sign, press Cancel and go back to step 2.",
                  systemImage: "exclamationmark.octagon.fill")
                .foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
        }
        step(4, "Press the **+** in this window, and choose **System Settings**.") {
            image("permission-apps")
            note("It’s in the Applications folder. No other app is needed.")
        }
        step(5, "Set the menu beside System Settings to **Always**, then press **Done**.") {
            note("MacTools notices and carries on by itself.")
        }
    }

    @ViewBuilder private func extraSteps(_ path: String) -> some View {
        Text("System Settings is allowed. The list of devices in it is a program of its own, and macOS wants that allowed too.")
            .fixedSize(horizontal: false, vertical: true)
        step(1, "Open **\(page)**. Find **MacTools** in the list and click the **ⓘ** beside it.") {
            Button("Open the page", action: open)
            note("Don’t press the **+** under this list. That one is for apps that control others, and here that’s MacTools.")
        }
        step(2, "Copy this path.") {
            Text(path).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
            Button("Copy path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(path, forType: .string)
            }
        }
        step(3, "Check that the window’s title is **MacTools**, then press the **+** inside it.") {
            image("permission-apps")
        }
        step(4, "In the window to choose an app, press **⌘⇧G**, paste the path, press **Return**, then **Open**.") {
            note("**com.apple.BluetoothSettings** appears in the MacTools window.")
        }
        step(5, "Set the menu beside it to **Always**, so the window looks like this, then press **Done**.") {
            image("permission-both")
            note("MacTools notices and carries on by itself.")
        }
        VStack(alignment: .leading, spacing: 8) {
            Label("If the title is com.apple.BluetoothSettings, it’s the wrong way round: that lets Bluetooth control MacTools. Press Done, select com.apple.BluetoothSettings in the list, press **−** to remove it, and go back to step 1.",
                  systemImage: "xmark.octagon.fill")
                .foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            image("permission-wrong-way")
        }
    }

    private func step(_ n: Int, _ text: LocalizedStringKey, @ViewBuilder _ more: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(n)").font(.headline).foregroundStyle(.white)
                .frame(width: 26, height: 26).background(Color.accentColor, in: Circle())
            VStack(alignment: .leading, spacing: 8) {
                Text(text).font(.title3).fixedSize(horizontal: false, vertical: true).padding(.top, 2)
                more()
            }
        }
    }

    private func note(_ text: LocalizedStringKey) -> some View {
        Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func image(_ name: String) -> some View {
        if let i = picture(name) {
            Image(nsImage: i).resizable().aspectRatio(contentMode: .fit).frame(maxWidth: 420)
        }
    }
}
