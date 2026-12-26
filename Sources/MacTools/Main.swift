import AppKit

@main
enum Main {
    @MainActor static func main() {
        var args = Array(CommandLine.arguments.dropFirst())
        switch args.first {
        case "status":
            printStatus()
        case "controllers":
            controllersCommand(Array(args.dropFirst()))
        case "disk":
            args.removeFirst()
            do {
                var cli = CLI(args: args)
                try cli.run()
            } catch {
                fail("\(error)")
            }
        case let first? where !first.hasPrefix("-"):
            fail("unknown command \(first)\n\(usage)")
        default:
            let app = NSApplication.shared
            let delegate = AppDelegate()
            app.delegate = delegate
            app.setActivationPolicy(.accessory)
            app.run()
        }
    }
}
