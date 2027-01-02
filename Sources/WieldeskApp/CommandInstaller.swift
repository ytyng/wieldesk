import AppKit
import WieldeskCore

/// Install Command Line Tool… in the menu.
@MainActor
enum CommandInstaller {
    private static var isRunning = false

    static func run() {
        guard !isRunning, let executable = Bundle.main.executableURL?.resolvingSymlinksInPath().path else { return }
        let installation = CommandInstallation(executable: executable)
        guard !installation.isTranslocated else {
            return tell("The command was not installed.", "Move Wieldesk to the Applications folder, open it from there, and try again.")
        }
        var old: String?
        switch installation.place() {
        case .free: break
        case .installed: return succeeded(installation)
        case .occupied:
            return tell("The command was not installed.", "\(installation.link) is there already, and is not a link of Wieldesk. Remove it first.")
        case .link(let target, let isOurs):
            guard isOurs || mayReplace(installation.link, target) else { return }
            old = target
        }
        let script = installation.script(replacing: old)
        isRunning = true
        Task {
            // A question for the password may be open for long.
            let problem = await Task.detached { install(script) }.value
            isRunning = false
            runModally {
                if let problem { tell("The command was not installed.", problem) } else { succeeded(installation) }
            }
        }
    }

    /// - Returns: what went wrong, or nil.
    private nonisolated static func install(_ script: String) -> String? {
        let changed = "Something else appeared at \(CommandInstallation.standardLink) meanwhile. Nothing was changed."
        let (status, _) = execute("/bin/sh", ["-c", script])
        if status == 0 { return nil }
        if status == CommandInstallation.changedStatus { return changed }
        // The folder often belongs to the administrator.
        let (rootStatus, message) = execute("/usr/bin/osascript", ["-e", CommandInstallation.asAdministrator(script)])
        if rootStatus == 0 { return nil }
        return message.contains("(\(CommandInstallation.changedStatus))") ? changed : message
    }

    private nonisolated static func execute(_ program: String, _ arguments: [String]) -> (status: Int32, message: String) {
        let process = Process()
        let errors = Pipe()
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errors
        do {
            try process.run()
        } catch {
            return (-1, error.localizedDescription)
        }
        let message = (try? errors.fileHandleForReading.readToEnd()) ?? Data()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: message, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func mayReplace(_ link: String, _ target: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Replace \(link)?"
        alert.informativeText = "It is a link to something else:\n\(target)"
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Replace").hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }

    private static func succeeded(_ installation: CommandInstallation) {
        tell("The command wieldesk is installed.", "\(installation.link) belongs to \(installation.executable).\n\nTry wieldesk --help in Terminal.")
    }

    private static func tell(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.runModal()
    }
}
