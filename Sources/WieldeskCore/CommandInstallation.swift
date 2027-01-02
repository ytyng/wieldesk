import Foundation

/// Links `/usr/local/bin/wieldesk` to the app's executable, which acts as the
/// command when it is started through the link. An update of the app in the same
/// place keeps the link working.
public struct CommandInstallation: Equatable, Sendable {
    public enum Place: Equatable, Sendable {
        case free
        case installed
        /// A link from this or an older place of the app, or to something else.
        case link(to: String, isOurs: Bool)
        case occupied
    }

    public static let standardLink = "/usr/local/bin/wieldesk"
    /// The script found something else than what it was made for.
    public static let changedStatus: Int32 = 3

    public let executable: String
    public let link: String

    public init(executable: String, link: String = standardLink) {
        self.executable = executable
        self.link = link
    }

    /// macOS runs a downloaded app that was never moved from a path that is
    /// another one at the next start.
    public var isTranslocated: Bool { executable.contains("/AppTranslocation/") }

    public func place() -> Place {
        var status = stat()
        guard lstat(link, &status) == 0 else { return .free }
        guard status.st_mode & S_IFMT == S_IFLNK,
              let target = try? FileManager.default.destinationOfSymbolicLink(atPath: link) else { return .occupied }
        if target == executable { return .installed }
        return .link(to: target, isOurs: target.hasSuffix("/Wieldesk.app/Contents/MacOS/wieldesk"))
    }

    /// For `/bin/sh`. It may run as root, long after the user agreed, so it
    /// looks again: only the very link that was agreed on is replaced, and
    /// `ln` without -f fails if something appeared in a free place.
    /// - Parameter old: the target of the link to be replaced.
    public func script(replacing old: String?) -> String {
        let place = Self.quoted(link), target = Self.quoted(executable)
        let folder = Self.quoted((link as NSString).deletingLastPathComponent)
        let create = "mkdir -p \(folder) && ln -s \(target) \(place)"
        let isThere = "[ -e \(place) ] || [ -L \(place) ]"
        guard let old else { return "if \(isThere); then exit \(Self.changedStatus); fi; \(create)" }
        return "if [ -L \(place) ] && [ \"$(readlink \(place))\" = \(Self.quoted(old)) ]; "
            + "then ln -sfn \(target) \(place); "
            + "elif \(isThere); then exit \(Self.changedStatus); else \(create); fi"
    }

    /// The same for an administrator, who is asked for the password by macOS.
    public static func asAdministrator(_ script: String) -> String {
        let escaped = script.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "do shell script \"\(escaped)\" with administrator privileges"
    }

    private static func quoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
