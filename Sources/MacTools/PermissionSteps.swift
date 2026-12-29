// How to allow MacTools to control System Settings on macOS 27.3 and later, where
// apps can't ask with a dialog of their own. The pictures are of the real windows.
import SwiftUI

struct PermissionSteps: View {
    let page: String
    let open: () -> Void
    var picture: (String) -> NSImage? = { Bundle.main.image(forResource: $0) }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            step(1, "Open **\(page)** in System Settings.") {
                Button("Open the page", action: open)
            }
            step(2, "Press **+** at the bottom of the list. In the menu, under **Recently Requested**, choose **MacTools**.") {
                image("permission-list")
                note("Not in the menu? Press **Choose App…** and pick MacTools from your Applications folder.")
            }
            step(3, "Press **Choose Apps**.") {
                Label("Don’t press **Override System Protections**. It gives MacTools your whole Mac, which it doesn’t need. If you see a red warning sign, press Cancel and go back to step 2.",
                      systemImage: "exclamationmark.octagon.fill")
                    .foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            step(4, "Press the **+** in this window, and choose **System Settings**.") {
                image("permission-apps")
                note("It’s in the Applications folder. No other app is needed.")
            }
            step(5, "Set the menu beside System Settings to **At Any Time**, then press **Done**.") {
                note("MacTools notices and carries on by itself.")
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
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
