import Foundation

/// A saved SSH terminal connection. Kept apart from the FTP, FTPS and SFTP servers (SiteStore): those are for
/// the file panels, these are for terminals. It logs in with a password, a key file such as a .pem, or runs a
/// command of its own, such as `ssh -p 2222 root@host`.
public struct SSHConnection: Codable, Equatable, Identifiable {
    public var id: UUID
    public var name: String
    public var host: String
    public var port: Int
    public var user: String
    /// A private key on this Mac, such as a .pem file.
    public var keyFile: String?
    /// Another saved connection to go through, for machines that only accept certain addresses.
    public var jumpID: UUID?
    /// When filled in, the terminal runs this instead of building an ssh command from the fields above.
    public var command: String?

    public init(id: UUID = UUID(), name: String = "", host: String = "", port: Int = 22, user: String = "", keyFile: String? = nil, jumpID: UUID? = nil, command: String? = nil) {
        self.id = id
        self.name = name
        self.host = host
        self.port = port
        self.user = user
        self.keyFile = keyFile
        self.jumpID = jumpID
        self.command = command
    }

    /// The command to run, when there is one.
    public var terminalCommand: String? {
        let text = (command ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// There is something to connect to: an address, or a command of its own.
    public var canOpen: Bool { !host.trimmingCharacters(in: .whitespaces).isEmpty || terminalCommand != nil }

    /// "user@host", with the port when it is not 22, or the command.
    public var detail: String {
        if let command = terminalCommand { return command }
        let who = user.isEmpty ? host : "\(user)@\(host)"
        return port == 22 ? who : "\(who):\(port)"
    }

    /// The same thing as a server, for the SSH client that builds the command line.
    public var site: Site {
        Site(id: id, name: name, proto: .ssh, host: host, port: port, user: user, keyFile: keyFile, jumpSiteID: jumpID)
    }
}

/// The saved SSH connections. Settings are in UserDefaults; passwords are only in the Keychain.
public final class SSHStore {
    private static let key = "ssh.connections.v1"
    private let defaults: UserDefaults
    private let passwords: SiteStore

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        passwords = SiteStore(defaults: defaults)
    }

    public func load() -> [SSHConnection] {
        guard let data = defaults.data(forKey: Self.key) else { return [] }
        return (try? JSONDecoder().decode([SSHConnection].self, from: data)) ?? []
    }

    public func save(_ connections: [SSHConnection]) {
        if let data = try? JSONEncoder().encode(connections) { defaults.set(data, forKey: Self.key) }
    }

    public func password(for id: UUID) -> String { passwords.password(for: id) }

    public func setPassword(_ password: String, for id: UUID) { passwords.setPassword(password, for: id) }

    /// The connections to pass through on the way to `connection`, nearest to it first. A loop stops instead of hanging.
    public func hops(for connection: SSHConnection) -> [SSHClient.Hop] {
        let all = load()
        var result: [SSHClient.Hop] = []
        var seen = [connection.id]
        var next = connection.jumpID
        while let id = next, !seen.contains(id), let hop = all.first(where: { $0.id == id }), !hop.host.isEmpty {
            result.append(SSHClient.Hop(site: hop.site, password: password(for: id)))
            seen.append(id)
            next = hop.jumpID
        }
        return result
    }
}
