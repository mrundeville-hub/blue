import AppKit

// One binary: `blue <command>` is the CLI / MCP server, no arguments launches the browser.
let args = Array(CommandLine.arguments.dropFirst())
if let first = args.first, CLI.isCommand(first) {
    CLI.run(args)
} else if ["-h", "--help"].contains(args.first) {
    CLI.run(["help"])
} else if let first = args.first, first.contains(" ") { // no flag or URL macOS passes has a space; a task may well name a URL
    CLI.run(["task"] + args) // `blue "summarize my unread mail"`
} else if let id = Bundle.main.bundleIdentifier, let running = NSRunningApplication.runningApplications(withBundleIdentifier: id).first(where: { $0 != .current && !$0.isTerminated }) {
    running.activate() // two browsers on the same tabs and history would overwrite each other
} else if !Updates.takeName() {
    SamesameApp.main()
}
