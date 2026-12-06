import XCTest
@testable import MacdowsCore

final class ServerImporterTests: XCTestCase {
    private let config = """
    Host web-box
        HostName 203.0.113.10
        Port 2222
        User root

    Host inner
        HostName 198.51.100.7
        User deploy
        ProxyCommand ssh web-box "nc -s 203.0.113.10 %h %p"

    Host aliased
        HostName 198.51.100.8
        HostKeyAlias 198.51.100.88

    Host db db2 203.0.113.20
      HostName 203.0.113.20
      User admin
      IdentityFile ~/.ssh/db_key
      IdentitiesOnly yes

    Host *
        ServerAliveInterval 30
    """

    func testConfigGivesOneServerPerRealHost() {
        let servers = ServerImporter.parseConfig(config, home: "/Users/me")
        XCTAssertEqual(servers.map(\.name), ["web-box", "inner", "aliased", "db"])
        XCTAssertEqual(servers[2].aliases, ["198.51.100.88"])
        XCTAssertEqual(servers[0].port, 2222)
        XCTAssertEqual(servers[0].user, "root")
        XCTAssertEqual(servers[1].jump, "web-box")
        XCTAssertEqual(servers[3].keyFile, "/Users/me/.ssh/db_key")
        XCTAssertEqual(servers[3].host, "203.0.113.20")
    }

    func testKnownHostsSkipsHashedAndReadsPorts() {
        let text = """
        |1|abc=|def= ssh-ed25519 AAAA
        example.org,203.0.113.5 ssh-ed25519 AAAA
        [files.example.net]:2200 ecdsa-sha2-nistp256 AAAA
        *.wild.example ssh-rsa AAAA
        """
        let hosts = ServerImporter.parseKnownHosts(text)
        XCTAssertEqual(hosts.count, 2)
        XCTAssertEqual(hosts[0].names, ["example.org", "203.0.113.5"])
        XCTAssertEqual(hosts[1].names, ["files.example.net"])
        XCTAssertEqual(hosts[1].port, 2200)
    }

    func testHistoryCommands() {
        func use(_ command: String) -> ServerImporter.HistoryUse? { ServerImporter.parseCommand(command) }
        XCTAssertEqual(use("ssh root@203.0.113.30 -p 2222")?.port, 2222)
        XCTAssertEqual(use("ssh root@203.0.113.30 -p 2222")?.user, "root")
        XCTAssertEqual(use("ssh -i ./key.pem ec2@198.51.100.9")?.key, "./key.pem")
        XCTAssertEqual(use("scp -i k.pem file.php ec2@198.51.100.9:/home/ec2/")?.host, "198.51.100.9")
        XCTAssertEqual(use("sftp -P 2200 bob@files.example.net")?.port, 2200)
        XCTAssertEqual(use("ssh -J gate deploy@198.51.100.7")?.jump, "gate")
        XCTAssertEqual(use("ssh -o ProxyCommand='ssh gate \"nc %h %p\"' web@198.51.100.7")?.jump, "gate")
        XCTAssertEqual(use("ssh -N -L 8080:127.0.0.1:80 ec2@198.51.100.9")?.host, "198.51.100.9")
        XCTAssertEqual(use("ssh myalias 'tail -f /var/log/x'")?.host, "myalias")
        // Not a server, or not certain.
        XCTAssertNil(use("ssh root@203.0.113.30 -p 22xyz#pw@"))
        XCTAssertNil(use("ssh root@999.1.1.1"))
        XCTAssertNil(use("ssh -i ./key.pem \\"))
        XCTAssertNil(use("sshpass -p x ssh root@203.0.113.30"))
        XCTAssertNil(use("ls -la"))
    }

    func testZshHistoryLinesAndSemicolons() {
        let text = ": 1700000000:0;ssh root@203.0.113.30 -p 2222\n: 1700000001:0;cd /tmp && ssh bob@203.0.113.31\nplain ssh line\nssh carol@203.0.113.32"
        XCTAssertEqual(ServerImporter.parseHistory(text).map(\.host), ["203.0.113.30", "203.0.113.31", "203.0.113.32"])
    }

    func testMergeKeepsRealServersAndDropsTypos() {
        let configServers = ServerImporter.parseConfig(config, home: "/Users/me")
        let history = [
            "ssh root@203.0.113.10 -p 2222", "ssh root@203.0.113.10 -p 2222", "ssh web-box",
            "ssh me@198.51.100.50", "ssh me@198.51.100.50", "ssh me@198.51.100.50", "ssh me@198.51.100.50", "ssh me@198.51.100.50",   // five times: a real habit
            "ssh me@198.51.100.51", "scp f me@198.51.100.77:/x", "scp f me@198.51.100.77:/x", "scp f me@198.51.100.77:/x",   // a typo, repeated, but not enough
            "ssh me@198.51.100.88",
            "ssh ops@198.51.100.52",                                                  // once, but in known_hosts
        ].compactMap { ServerImporter.parseCommand($0) }
        let known = ServerImporter.parseKnownHosts("198.51.100.52 ssh-ed25519 AAAA\nexample.org,203.0.113.5 ssh-ed25519 AAAA\ngithub.com ssh-ed25519 AAAA")
        let merged = ServerImporter.merge(config: configServers, knownHosts: known, history: history, home: "/Users/me", fileExists: { _ in false })
        let hosts = Set(merged.map(\.host))
        XCTAssertTrue(hosts.contains("198.51.100.50"))
        XCTAssertTrue(hosts.contains("198.51.100.52"))
        XCTAssertTrue(hosts.contains("example.org"))
        XCTAssertFalse(hosts.contains("198.51.100.51"), "a one-time unknown address is a typo")
        XCTAssertFalse(hosts.contains("github.com"))
        XCTAssertEqual(merged.filter { $0.host == "203.0.113.10" }.count, 1, "history for a configured server adds nothing new")
        XCTAssertEqual(merged.first { $0.host == "203.0.113.10" }?.uses, 3)
        XCTAssertFalse(merged.contains { $0.host == "198.51.100.77" })
        XCTAssertEqual(Set(merged.map(\.name)).count, merged.count, "names are unique")
    }

    func testAddSkipsWhatIsSavedAndLinksTheJump() {
        let found = [
            ImportedServer(name: "web-box", host: "203.0.113.10", port: 2222, user: "root", keyFile: nil, jump: nil),
            ImportedServer(name: "inner", host: "198.51.100.7", port: 22, user: "deploy", keyFile: nil, jump: "web-box"),
        ]
        let saved = [Site(name: "my ftp", proto: .ftp, host: "ftp.example.org")]
        let first = ServerImporter.add(found, to: saved)
        XCTAssertEqual(first.added.count, 2)
        let inner = first.sites.first { $0.name == "inner" }
        XCTAssertEqual(inner?.jumpSiteID, first.sites.first { $0.name == "web-box" }?.id)
        XCTAssertEqual(first.sites.first { $0.name == "my ftp" }, saved[0], "saved servers are not touched")
        // Running it again adds nothing.
        XCTAssertTrue(ServerImporter.add(found, to: first.sites).added.isEmpty)
    }

    func testSiteWithCommand() {
        var site = Site(name: "x", proto: .ssh, host: "", command: "  ssh -p 2222 root@host  ")
        XCTAssertTrue(site.canOpenTerminal)
        XCTAssertEqual(site.terminalCommand, "ssh -p 2222 root@host")
        site.command = nil
        XCTAssertFalse(site.canOpenTerminal)
        // A site saved before commands existed still loads.
        let old = #"{"id":"11111111-1111-1111-1111-111111111111","name":"o","proto":"ssh","host":"h","port":22,"user":"u","path":"/","mode":"auto","encoding":"auto","parallel":2,"verifyTLS":true}"#
        XCTAssertNil(try JSONDecoder().decode(Site.self, from: Data(old.utf8)).command)
    }
}

/// Prints what an import would add on this Mac, saving nothing. MC_IMPORT_PREVIEW=1 swift test --filter ImportPreview
final class ImportPreviewTests: XCTestCase {
    func testPreviewOnThisMac() throws {
        guard ProcessInfo.processInfo.environment["MC_IMPORT_PREVIEW"] != nil else { throw XCTSkip("Set MC_IMPORT_PREVIEW=1") }
        let found = ServerImporter.scan()
        print("IMPORT-PREVIEW \(found.count) servers")
        for server in found {
            print("IMPORT-PREVIEW \(server.name) | \(server.user.isEmpty ? "-" : server.user)@\(server.host):\(server.port) | key=\(server.keyFile.map { ($0 as NSString).lastPathComponent } ?? "-") | via=\(server.jump ?? "-") | uses=\(server.uses)")
        }
    }
}
