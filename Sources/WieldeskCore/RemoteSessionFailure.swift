import Foundation

/// Why a session ended, in terms the user can act on.
public struct RemoteSessionFailure: Error, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case authentication
        case hostNotFound
        /// "No route to host": also what macOS answers an app that may not use
        /// the local network.
        case unreachable
        case refused
        case timedOut
        case closed
        case unsupported
        /// The detail is what `ssh` said.
        case tunnel
    }

    public let kind: Kind
    /// The underlying error's own words.
    public let detail: String

    public init(kind: Kind, detail: String) {
        self.kind = kind
        self.detail = detail
    }

    public static func kind(posixCode: Int32) -> Kind {
        switch posixCode {
        case EHOSTUNREACH, ENETUNREACH, ENETDOWN, EHOSTDOWN, EPERM, EACCES: .unreachable
        case ECONNREFUSED: .refused
        case ETIMEDOUT: .timedOut
        default: .closed
        }
    }

    public static func kind(dnsCode: Int32) -> Kind {
        // kDNSServiceErr_PolicyDenied: the local network permission is missing.
        dnsCode == -65570 ? .unreachable : .hostNotFound
    }

    public func title(host: String) -> String {
        switch kind {
        case .authentication: "\(host) did not accept the user name or password."
        case .hostNotFound: "\(host) was not found."
        case .unreachable: "\(host) cannot be reached."
        case .refused: "\(host) refused the connection."
        case .timedOut: "\(host) did not answer."
        case .closed: "The connection to \(host) was lost."
        case .unsupported: "\(host) cannot be used."
        case .tunnel: "The SSH tunnel to \(host) failed."
        }
    }

    public var advice: String {
        switch kind {
        case .authentication:
            "Use an account that may share the screen of that computer."
        case .hostNotFound:
            "Look for a typing mistake in the address, and make sure that both computers are on the same network."
        case .unreachable:
            """
            If the computer is on, macOS may be blocking Wieldesk: turn it on in System Settings > \
            Privacy & Security > Local Network, then try again.
            """
        case .refused:
            "Make sure that Screen Sharing (or a VNC server) is turned on there, and that the port is right."
        case .timedOut:
            "The computer may be asleep or turned off, or a firewall may be blocking the port."
        case .closed, .unsupported:
            detail
        case .tunnel:
            """
            \(detail)

            Wieldesk cannot answer questions of ssh, such as for a passphrase or a new host key. Make sure that the \
            same connection works in Terminal without one.
            """
        }
    }
}
