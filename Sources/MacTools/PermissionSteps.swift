// How to allow MacTools to control System Settings on macOS 27.3 and later, where
// apps can't ask with a dialog of their own. The pictures are of the real windows.
import SwiftUI

struct PermissionSteps: View {
    let page: String
    let open: () -> Void
    var picture: (String) -> NSImage? = { Bundle.main.image(forResource: $0) }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            steps
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder private var steps: some View {
        Label("This lets MacTools control your whole Mac, not just Bluetooth. macOS offers a narrower choice, **Choose Apps**, but with it macOS hides the list of Bluetooth devices, so MacTools can’t press Forget. You can remove the permission again whenever you’re not moving controllers.",
              systemImage: "exclamationmark.triangle.fill")
            .fixedSize(horizontal: false, vertical: true)
        step(1, "Open **\(page)** in System Settings.") {
            Button("Open the page", action: open)
            note("Is MacTools already in the list? Select it and press **−** to remove it first.")
        }
        step(2, "Press **+** at the bottom of the list. In the menu, under **Recently Requested**, choose **MacTools**.") {
            image("permission-list")
            note("Not in the menu? Press **Choose App…** and pick MacTools from your Applications folder.")
        }
        step(3, "Press **Override System Protections**, on the left.") {
            image("permission-override")
        }
        step(4, "macOS warns you again and lists what this allows. Accept it to go on.") {
            note("MacTools notices and carries on by itself. If it doesn’t, choose **Quit MacTools** in its menu bar menu and open it again.")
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
