import WieldeskCore
import WieldeskVNC

/// The only place in the app that knows the protocols' own code.
enum Sessions {
    static func make(for connection: Connection) -> RemoteSession {
        let tunnel = connection.ssh.map { SSHTunnel(to: connection.host, port: connection.port, through: $0) }
        return switch connection.protocol {
        case .vnc: VNCSession(host: connection.host, port: connection.port, tunnel: tunnel)
        }
    }
}
