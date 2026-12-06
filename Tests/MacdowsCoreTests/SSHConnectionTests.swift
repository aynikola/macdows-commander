import XCTest
@testable import MacdowsCore

final class SSHConnectionTests: XCTestCase {
    private func store() -> SSHStore {
        let name = "mc-ssh-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return SSHStore(defaults: defaults)
    }

    func testSavesAndLoadsAndStaysApartFromSites() {
        let ssh = store()
        let one = SSHConnection(name: "web", host: "203.0.113.5", port: 2222, user: "root", keyFile: "/k/a.pem")
        ssh.save([one])
        XCTAssertEqual(ssh.load(), [one])
        XCTAssertEqual(ssh.load().first?.site.proto, .ssh)
        XCTAssertEqual(ssh.load().first?.site.port, 2222)
    }

    func testOpenAndDetail() {
        XCTAssertFalse(SSHConnection(name: "empty").canOpen)
        XCTAssertTrue(SSHConnection(name: "a", host: "h").canOpen)
        XCTAssertTrue(SSHConnection(name: "b", command: " ssh x ").canOpen)
        XCTAssertEqual(SSHConnection(name: "b", command: " ssh x ").terminalCommand, "ssh x")
        XCTAssertEqual(SSHConnection(name: "a", host: "h", user: "u").detail, "u@h")
        XCTAssertEqual(SSHConnection(name: "a", host: "h", port: 2222, user: "u").detail, "u@h:2222")
        XCTAssertEqual(SSHConnection(name: "a", host: "h").detail, "h")
        XCTAssertEqual(SSHConnection(name: "a", command: "ssh -p 22 u@h").detail, "ssh -p 22 u@h")
    }

    func testJumpChainStopsAtALoop() {
        let ssh = store()
        var a = SSHConnection(name: "a", host: "a.example"), b = SSHConnection(name: "b", host: "b.example")
        a.jumpID = b.id
        b.jumpID = a.id
        ssh.save([a, b])
        let target = SSHConnection(name: "t", host: "t.example", jumpID: a.id)
        XCTAssertEqual(ssh.hops(for: target).count, 2)
        XCTAssertEqual(ssh.hops(for: a).count, 1, "a loop back to itself stops")
    }
}
