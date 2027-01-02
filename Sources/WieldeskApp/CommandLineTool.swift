import Foundation
import MachO
import WieldeskCore

/// The executable as the command `wieldesk`, started through the link that the
/// menu installs. It only passes the request on and returns: an app that runs
/// as a child of the terminal would use the terminal's permissions, and end
/// with it.
struct CommandLineTool {
    private let bundle: URL?

    /// - Returns: nil if this is the app itself.
    init?() {
        var size: UInt32 = 0
        _NSGetExecutablePath(nil, &size)
        var buffer = [CChar](repeating: 0, count: Int(size) + 1)
        var status = stat()
        guard _NSGetExecutablePath(&buffer, &size) == 0, lstat(buffer, &status) == 0,
              status.st_mode & S_IFMT == S_IFLNK else { return nil }
        let executable = URL(fileURLWithPath: String(cString: buffer)).resolvingSymlinksInPath()
        let app = executable.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        bundle = app.pathExtension == "app" ? app : nil
    }

    /// - Returns: the exit status.
    func run() -> Int32 {
        do {
            guard let bundle else { return fail("The command does not belong to a Wieldesk.app. Install it again from the app's menu.") }
            switch try CommandLineArguments(Array(CommandLine.arguments.dropFirst())) {
            case .help: print(CommandLineArguments.usage)
            case .version:
                print("Wieldesk \(Bundle(url: bundle)?.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?")")
            case .show: return start(bundle)
            case .open(let request): return try pass(request, to: bundle)
            }
            return 0
        } catch let problem as CommandLineArguments.Problem {
            return fail("\(problem.reason)\nTry: wieldesk --help", status: 2)
        } catch let refusal as CommandSocket.Refusal {
            return fail(refusal.reason)
        } catch {
            return fail("Wieldesk cannot be reached: \(error.localizedDescription)")
        }
    }

    private func pass(_ request: OpenRequest, to bundle: URL) throws -> Int32 {
        // The app is asked first: what opening it means depends on it.
        if try CommandSocket.send(request) { return start(bundle) }
        let status = start(bundle)
        guard status == 0 else { return status }
        for _ in 0..<200 {
            usleep(100_000)
            if try CommandSocket.send(request) { return 0 }
        }
        return fail("Wieldesk did not start.")
    }

    /// Through Launch Services, which starts the app, or brings it to the front.
    private func start(_ bundle: URL) -> Int32 {
        let open = Process()
        open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        open.arguments = [bundle.path]
        do {
            try open.run()
        } catch {
            return fail("open did not start: \(error.localizedDescription)")
        }
        open.waitUntilExit()
        return open.terminationStatus
    }

    private func fail(_ reason: String, status: Int32 = 1) -> Int32 {
        FileHandle.standardError.write(Data("wieldesk: \(reason)\n".utf8))
        return status
    }
}
