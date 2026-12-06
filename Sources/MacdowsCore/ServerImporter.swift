import Foundation

/// Finds the SSH servers a person already connects to from this Mac, so they need not be typed in again:
/// ~/.ssh/config, the hosts in ~/.ssh/known_hosts (every one was connected to once), and the ssh, sftp
/// and scp commands in the shell history. Passwords are never read.
public struct ImportedServer: Equatable {
    public var name: String
    public var host: String
    public var port: Int
    public var user: String
    public var keyFile: String?
    /// The name or address of a server this one is reached through.
    public var jump: String?
    public var uses: Int = 0
    /// Other names the same server goes by: its other `Host` names and its `HostKeyAlias`.
    public var aliases: [String] = []
}

public enum ServerImporter {
    // MARK: ~/.ssh/config

    /// One entry per `Host` block that names a real machine; blocks with patterns (`Host *`) are settings, not servers.
    public static func parseConfig(_ text: String, home: String) -> [ImportedServer] {
        var result: [ImportedServer] = []
        var aliases: [String] = []
        var options: [String: String] = [:]

        func finish() {
            defer { aliases = []; options = [:] }
            guard !aliases.isEmpty else { return }
            let name = aliases.first { !isIPAddress($0) } ?? aliases[0]
            let host = options["hostname"] ?? aliases[0]
            guard isValidHost(host) else { return }
            var key = options["identityfile"].map { expand($0, home: home) }
            if let found = key, found.contains("%") { key = nil }
            var jump: String?
            if let value = options["proxyjump"], let first = value.split(separator: ",").first {
                jump = hostPart(of: String(first))
            } else if let command = options["proxycommand"], let alias = sshTarget(in: command) {
                jump = alias
            }
            let others = aliases.filter { $0 != name } + (options["hostkeyalias"].map { [$0] } ?? [])
            result.append(ImportedServer(name: name, host: host, port: options["port"].flatMap(portNumber) ?? 22, user: options["user"] ?? "", keyFile: key, jump: jump, aliases: others))
        }

        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let parts = line.split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" || $0 == "=" }).map(String.init)
            guard parts.count == 2 else { continue }
            let keyword = parts[0].lowercased()
            let value = parts[1].trimmingCharacters(in: CharacterSet(charactersIn: " \t=")).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            if keyword == "host" {
                finish()
                aliases = value.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init).filter { !$0.contains("*") && !$0.contains("?") && !$0.hasPrefix("!") }
            } else if keyword == "match" {
                finish()
            } else if options[keyword] == nil {
                options[keyword] = value
            }
        }
        finish()
        return result
    }

    // MARK: known_hosts

    public struct KnownHost: Equatable {
        public var names: [String]
        public var port: Int
    }

    /// The machines whose host key was accepted. Hashed entries cannot be read and are skipped.
    public static func parseKnownHosts(_ text: String) -> [KnownHost] {
        var result: [KnownHost] = []
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix("|") || line.hasPrefix("@") { continue }
            guard let list = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).first else { continue }
            var names: [String] = []
            var port = 22
            for entry in list.split(separator: ",") {
                var host = String(entry)
                if host.hasPrefix("["), let close = host.firstIndex(of: "]") {
                    let after = host[host.index(after: close)...]
                    if after.hasPrefix(":"), let number = portNumber(String(after.dropFirst())) { port = number }
                    host = String(host[host.index(after: host.startIndex)..<close])
                }
                if host.contains("*") || host.contains("?") || host.hasPrefix("!") || !isValidHost(host) { continue }
                names.append(host)
            }
            if !names.isEmpty { result.append(KnownHost(names: names, port: port)) }
        }
        return result
    }

    /// Code hosts are visited by git, not by a person at a shell.
    static let codeHosts: Set<String> = ["github.com", "gitlab.com", "bitbucket.org", "ssh.dev.azure.com", "vs-ssh.visualstudio.com", "codeberg.org", "git.sr.ht"]

    // MARK: Shell history

    public struct HistoryUse: Equatable {
        public var user: String?
        public var host: String
        public var port: Int?
        public var key: String?
        public var jump: String?
    }

    private static let sshArgumentOptions: [String: Set<Character>] = [
        "ssh": Set("BbcDEeFIiJLlmOopQRSWw"), "mosh": Set(), "sftp": Set("BbcDFiJloPRsS"), "scp": Set("cFiJloPS"),
    ]

    /// The ssh, sftp, scp and mosh commands of a zsh or bash history file. A command that cannot be read with
    /// certainty, such as a port that is not a number, is left out.
    public static func parseHistory(_ text: String) -> [HistoryUse] {
        var result: [HistoryUse] = []
        for raw in text.components(separatedBy: .newlines) {
            var line = raw
            // zsh keeps ": 1700000000:0;command".
            if line.hasPrefix(": "), let semicolon = line.firstIndex(of: ";") { line = String(line[line.index(after: semicolon)...]) }
            for segment in line.components(separatedBy: CharacterSet(charactersIn: ";&|")) {
                if let use = parseCommand(segment) { result.append(use) }
            }
        }
        return result
    }

    static func parseCommand(_ command: String) -> HistoryUse? {
        let tokens = shellSplit(command)
        guard let program = tokens.first, let takesArgument = sshArgumentOptions[program] else { return nil }
        var use = HistoryUse(user: nil, host: "")
        var destination: String?
        var index = 1
        while index < tokens.count {
            let token = tokens[index]
            index += 1
            // After the server only more options are read: the first plain word starts the remote command.
            if destination != nil, program != "scp", !token.hasPrefix("-") { break }
            if token.hasPrefix("-"), token.count > 1 {
                let letter = token[token.index(after: token.startIndex)]
                guard takesArgument.contains(letter) else { continue }
                // "-p22" and "-p 22" both mean the same.
                let attached = String(token.dropFirst(2))
                let value: String
                if !attached.isEmpty {
                    value = attached
                } else if index < tokens.count {
                    value = tokens[index]
                    index += 1
                } else {
                    return nil
                }
                switch letter {
                case "p", "P":
                    guard let number = portNumber(value) else { return nil }
                    use.port = number
                case "i": use.key = value
                case "l": use.user = value
                case "J": use.jump = value.split(separator: ",").first.map { hostPart(of: String($0)) }
                case "o":
                    let lower = value.lowercased()
                    if lower.hasPrefix("proxycommand="), let alias = sshTarget(in: String(value.dropFirst(13))) { use.jump = alias }
                    if lower.hasPrefix("port="), let number = portNumber(String(value.dropFirst(5))) { use.port = number }
                default: break
                }
            } else if destination == nil {
                if token.contains("=") && !token.contains("@") && !token.contains(":") && program != "scp" { continue }
                destination = token
            } else if program == "scp" {
                // scp has the server on either side: "file user@host:/path".
                if destination.map({ !$0.contains(":") }) ?? true { destination = token }
            }
        }
        guard var target = destination else { return nil }
        if program == "scp" || program == "sftp" {
            // "host:path" and "user@host:path": only the part before the colon is the server.
            if let colon = target.firstIndex(of: ":"), !target.hasPrefix("[") { target = String(target[..<colon]) }
            if target.hasPrefix("sftp://") || target.hasPrefix("ssh://") { target = String(target.dropFirst(target.hasPrefix("sftp://") ? 7 : 6)) }
        }
        if let at = target.lastIndex(of: "@") {
            use.user = use.user ?? String(target[..<at])
            target = String(target[target.index(after: at)...])
        }
        guard isValidHost(target), program == "scp" ? destination?.contains(":") == true : true else { return nil }
        if let user = use.user, user.isEmpty || user.range(of: "^[A-Za-z0-9._-]+$", options: .regularExpression) == nil { return nil }
        use.host = target
        return use
    }

    // MARK: Putting it together

    /// Everything found, one entry per server. A history entry is kept when its host is in known_hosts or it was
    /// used at least `minimumUses` times, so a mistyped address does not become a server.
    public static func merge(config: [ImportedServer], knownHosts: [KnownHost], history: [HistoryUse], minimumUses: Int = 5, home: String = NSHomeDirectory(), fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> [ImportedServer] {
        var servers = config
        let known = Set(knownHosts.flatMap(\.names).map { $0.lowercased() })
        let aliasNames = Set(config.flatMap { [$0.name] + $0.aliases }.map { $0.lowercased() })

        // Count how often each server was used, by name or address.
        func index(ofHost host: String, port: Int?, user: String?) -> Int? {
            let lower = host.lowercased()
            return servers.firstIndex { $0.host.lowercased() == lower && (port == nil || $0.port == port) && (user == nil || $0.user.isEmpty || $0.user == user) }
                ?? servers.firstIndex { $0.name.lowercased() == lower || $0.aliases.contains { $0.lowercased() == lower } }
        }

        struct Key: Hashable { var user: String; var host: String }
        var groups: [Key: [HistoryUse]] = [:]
        for use in history {
            if aliasNames.contains(use.host.lowercased()) {
                if let found = index(ofHost: use.host, port: nil, user: nil) { servers[found].uses += 1 }
                continue
            }
            groups[Key(user: use.user ?? "", host: use.host.lowercased()), default: []].append(use)
        }
        for (key, uses) in groups.sorted(by: { $0.value.count > $1.value.count }) {
            let port = mostCommon(uses.compactMap(\.port)) ?? 22
            if let found = index(ofHost: key.host, port: port, user: key.user.isEmpty ? nil : key.user) {
                servers[found].uses += uses.count
                continue
            }
            guard known.contains(key.host) || uses.count >= minimumUses else { continue }
            let keyFile = mostCommon(uses.compactMap(\.key)).flatMap { resolveKey($0, home: home, fileExists: fileExists) }
            servers.append(ImportedServer(name: "", host: uses[0].host, port: port, user: key.user, keyFile: keyFile, jump: mostCommon(uses.compactMap(\.jump)), uses: uses.count))
        }

        // Machines that were connected to once and are in neither of the above.
        for entry in knownHosts {
            let names = entry.names.map { $0.lowercased() }
            if names.contains(where: { codeHosts.contains($0) || $0.hasSuffix(".github.com") }) { continue }
            if servers.contains(where: { server in names.contains(server.host.lowercased()) && server.port == entry.port }) { continue }
            if servers.contains(where: { server in server.aliases.contains { names.contains($0.lowercased()) } }) { continue }
            if servers.contains(where: { server in names.contains(server.host.lowercased()) }) && entry.port == 22 { continue }
            let host = entry.names.first { !isIPAddress($0) } ?? entry.names[0]
            servers.append(ImportedServer(name: "", host: host, port: entry.port, user: "", keyFile: nil, jump: nil, uses: 0))
        }

        // Names: the config's own, else the address, with the user or port added where two would be the same.
        var taken = Set(servers.map(\.name).filter { !$0.isEmpty }.map { $0.lowercased() })
        for index in servers.indices where servers[index].name.isEmpty {
            var name = servers[index].host
            if taken.contains(name.lowercased()), !servers[index].user.isEmpty { name += " (\(servers[index].user))" }
            if taken.contains(name.lowercased()) { name += " :\(servers[index].port)" }
            taken.insert(name.lowercased())
            servers[index].name = name
        }
        return servers.sorted { $0.uses != $1.uses ? $0.uses > $1.uses : $0.name.lowercased() < $1.name.lowercased() }
    }

    /// Reads the three sources under a home folder.
    public static func scan(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [ImportedServer] {
        func read(_ path: String) -> String {
            guard let data = try? Data(contentsOf: home.appendingPathComponent(path)) else { return "" }
            return String(decoding: data.filter { $0 != 0 }, as: UTF8.self)
        }
        let config = parseConfig(read(".ssh/config"), home: home.path)
        let known = parseKnownHosts(read(".ssh/known_hosts"))
        let history = parseHistory(read(".zsh_history")) + parseHistory(read(".bash_history"))
        return merge(config: config, knownHosts: known, history: history, home: home.path)
    }

    /// Adds what is not in the list yet, matched by address, port and user. Saved servers are never changed.
    public static func add(_ found: [ImportedServer], to existing: [Site]) -> (sites: [Site], added: [Site]) {
        var sites = existing
        var added: [Site] = []
        func has(_ server: ImportedServer) -> Bool {
            sites.contains { $0.proto == .ssh && $0.host.lowercased() == server.host.lowercased() && $0.port == server.port && ($0.user.lowercased() == server.user.lowercased() || server.user.isEmpty) }
        }
        var created: [(site: Site, jump: String?)] = []
        for server in found where !has(server) {
            var site = Site(name: server.name, proto: .ssh, host: server.host, port: server.port, user: server.user, keyFile: server.keyFile)
            // A name that is already used by another saved server gets the address added.
            if sites.contains(where: { $0.name.lowercased() == site.name.lowercased() }) { site.name += " · \(server.host)" }
            sites.append(site)
            created.append((site, server.jump))
        }
        // The server to go through is another saved one, by its name or address.
        for (site, jump) in created {
            guard let jump, let target = sites.first(where: { $0.proto == .ssh && $0.id != site.id && ($0.name.lowercased() == jump.lowercased() || $0.host.lowercased() == jump.lowercased()) }),
                  let position = sites.firstIndex(where: { $0.id == site.id }) else { continue }
            sites[position].jumpSiteID = target.id
        }
        added = created.compactMap { made in sites.first { $0.id == made.site.id } }
        return (sites, added)
    }

    // MARK: Small helpers

    static func isIPAddress(_ text: String) -> Bool {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.allSatisfy { Int($0).map { (0...255).contains($0) } ?? false }
    }

    /// A name or address that a person could type: letters, digits, dots and dashes. A string of digits and dots must be a real IPv4 address.
    static func isValidHost(_ text: String) -> Bool {
        guard !text.isEmpty, text.count <= 253, text.range(of: "^[A-Za-z0-9]([A-Za-z0-9._-]*[A-Za-z0-9])?$", options: .regularExpression) != nil else { return false }
        if text.allSatisfy({ $0.isNumber || $0 == "." }) { return isIPAddress(text) }
        return true
    }

    static func portNumber(_ text: String) -> Int? {
        guard !text.isEmpty, text.allSatisfy(\.isNumber), let value = Int(text), (1...65535).contains(value) else { return nil }
        return value
    }

    /// "user@host:22" → "host".
    static func hostPart(of text: String) -> String {
        var value = text
        if let at = value.lastIndex(of: "@") { value = String(value[value.index(after: at)...]) }
        if let colon = value.lastIndex(of: ":") { value = String(value[..<colon]) }
        return value
    }

    /// The first word after `ssh` and its options in a ProxyCommand such as `ssh jumpbox "nc %h %p"`.
    static func sshTarget(in command: String) -> String? {
        let tokens = shellSplit(command)
        guard tokens.first == "ssh" else { return nil }
        var index = 1
        while index < tokens.count {
            let token = tokens[index]
            if token.hasPrefix("-") {
                index += sshArgumentOptions["ssh"]?.contains(token.dropFirst().first ?? " ") == true && token.count == 2 ? 2 : 1
                continue
            }
            let host = hostPart(of: token)
            return isValidHost(host) ? host : nil
        }
        return nil
    }

    static func expand(_ path: String, home: String) -> String {
        path.hasPrefix("~/") ? home + "/" + path.dropFirst(2) : path
    }

    /// A key named in a command, as a file that exists: as given, or in ~/.ssh or a usual download folder.
    static func resolveKey(_ name: String, home: String, fileExists: (String) -> Bool) -> String? {
        let path = expand(name, home: home)
        if path.hasPrefix("/"), fileExists(path) { return path }
        let base = (path as NSString).lastPathComponent
        for folder in [".ssh", "Downloads", "Desktop", "Documents"] {
            let candidate = "\(home)/\(folder)/\(base)"
            if fileExists(candidate) { return candidate }
        }
        return nil
    }

    static func mostCommon<T: Hashable>(_ values: [T]) -> T? {
        var counts: [T: Int] = [:]
        values.forEach { counts[$0, default: 0] += 1 }
        return counts.max { $0.value < $1.value }?.key
    }

    /// Splits a command line into words the way a shell does, for quotes and backslashes.
    static func shellSplit(_ text: String) -> [String] {
        var words: [String] = []
        var current = ""
        var quote: Character?
        var started = false
        var escaped = false
        for character in text {
            if escaped {
                current.append(character)
                escaped = false
            } else if character == "\\" && quote != "'" {
                escaped = true
            } else if let open = quote {
                if character == open { quote = nil } else { current.append(character) }
            } else if character == "'" || character == "\"" {
                quote = character
                started = true
            } else if character == " " || character == "\t" {
                if started || !current.isEmpty { words.append(current) }
                current = ""
                started = false
            } else {
                current.append(character)
            }
        }
        if started || !current.isEmpty { words.append(current) }
        return words
    }
}
