/// A line of the connection list: a saved connection, an open session, or both.
public struct ConnectionRow: Equatable, Sendable {
    public typealias SessionID = Int

    public let connection: Connection
    public let isSaved: Bool
    public let session: SessionID?

    public init(connection: Connection, isSaved: Bool, session: SessionID?) {
        self.connection = connection
        self.isSaved = isSaved
        self.session = session
    }

    /// The saved connections in their order, then the sessions that belong to
    /// none of them.
    ///
    /// A session belongs to a connection only if it goes to the same server:
    /// after a change of the address the row would show the wrong computer. The
    /// name decides first. Without it, the server and the account do, if there is
    /// just one such connection that has no session: it was renamed.
    public static func make(
        saved: [Connection], sessions: [(id: SessionID, connection: Connection)]
    ) -> [ConnectionRow] {
        var owners: [Int: SessionID] = [:]
        var others: [(id: SessionID, connection: Connection)] = []
        for session in sessions {
            let index = saved.indices.first {
                owners[$0] == nil && saved[$0].name == session.connection.name
                    && saved[$0].keychainAccount == session.connection.keychainAccount
            }
            if let index { owners[index] = session.id } else { others.append(session) }
        }
        var unsaved: [ConnectionRow] = []
        for session in others {
            let matches = saved.indices.filter {
                owners[$0] == nil && saved[$0].keychainAccount == session.connection.keychainAccount
                    && saved[$0].username == session.connection.username
            }
            if matches.count == 1 {
                owners[matches[0]] = session.id
            } else {
                unsaved.append(ConnectionRow(connection: session.connection, isSaved: false, session: session.id))
            }
        }
        return saved.indices.map { ConnectionRow(connection: saved[$0], isSaved: true, session: owners[$0]) } + unsaved
    }

    /// The open session a connection would be opened a second time for.
    public static func session(
        for connection: Connection, saved: [Connection], sessions: [(id: SessionID, connection: Connection)]
    ) -> SessionID? {
        if saved.contains(connection) {
            return make(saved: saved, sessions: sessions).first { $0.isSaved && $0.connection.name == connection.name }?.session
        }
        return sessions.first {
            $0.connection.keychainAccount == connection.keychainAccount && $0.connection.username == connection.username
        }?.id
    }

    /// Where the selection goes when the rows change.
    /// - Parameter name: the new name of the selected connection, if it got one.
    public static func index(of selected: ConnectionRow?, renamedTo name: String? = nil, in rows: [ConnectionRow]) -> Int? {
        if name == nil, let session = selected?.session, let index = rows.firstIndex(where: { $0.session == session }) {
            return index
        }
        let wanted = name ?? selected?.connection.name
        return rows.firstIndex { $0.isSaved && $0.connection.name == wanted }
            ?? rows.firstIndex { $0.connection.name == wanted }
            ?? rows.indices.first
    }
}
