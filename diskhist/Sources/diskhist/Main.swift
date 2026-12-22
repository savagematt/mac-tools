import Foundation

@main
enum Main {
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        // Finder starts the app with no arguments.
        if args.isEmpty { return DiskHistApp.main() }
        do {
            var cli = CLI(args: args)
            try cli.run()
        } catch {
            fail("\(error)")
        }
    }
}
