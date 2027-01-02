import AppKit
import os

let logger = Logger(subsystem: "com.ytyng.wieldesk", category: "app")

@main
enum Main {
    static func main() {
        if let command = CommandLineTool() { exit(command.run()) }
        // AppKit calls main() on the main thread; assumeIsolated says so to the
        // compiler so that the main-actor delegate can be created here.
        MainActor.assumeIsolated {
            let app = NSApplication.shared
            let delegate = AppDelegate()
            app.delegate = delegate
            // The bare executable of `swift run` would otherwise have no Dock
            // icon and no menu bar.
            _ = app.setActivationPolicy(.regular)
            withExtendedLifetime(delegate) {
                app.run()
            }
        }
    }
}
