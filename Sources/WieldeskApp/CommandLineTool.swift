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
            case .open(let request):
                // The app is asked first: what opening it means depends on it.
                if try CommandSocket.send(.open(request)) != nil { return start(bundle) }
                return try startAndSend(.open(request), to: bundle)
            case .keyMap(let request):
                let command = AppCommand.keyMap(request)
                guard let answer = try CommandSocket.send(command) else {
                    return try startAndSend(command, to: bundle, options: ["-g"])
                }
                show(answer)
            case .keyNames:
                print("On this Mac:\n\(Self.columns(KeyMap.sourceNames))\n\nOn the remote computer:\n\(Self.columns(KeyMap.targetNames))")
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

    private func startAndSend(_ command: AppCommand, to bundle: URL, options: [String] = []) throws -> Int32 {
        let status = start(bundle, options: options)
        guard status == 0 else { return status }
        for _ in 0..<200 {
            usleep(100_000)
            guard let answer = try CommandSocket.send(command) else { continue }
            show(answer)
            return 0
        }
        return fail("Wieldesk did not start.")
    }

    private func show(_ answer: AppAnswer) {
        if let output = answer.output, !output.isEmpty { print(output) }
    }

    private static func columns(_ names: [String]) -> String {
        let width = (names.map(\.count).max() ?? 0) + 2
        return stride(from: 0, to: names.count, by: 4).map { start in
            "  " + names[start..<min(start + 4, names.count)]
                .map { $0.padding(toLength: width, withPad: " ", startingAt: 0) }.joined()
                .trimmingCharacters(in: .whitespaces)
        }.joined(separator: "\n")
    }

    /// Through Launch Services, which starts the app, or brings it to the front.
    private func start(_ bundle: URL, options: [String] = []) -> Int32 {
        let open = Process()
        open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        open.arguments = options + [bundle.path]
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
