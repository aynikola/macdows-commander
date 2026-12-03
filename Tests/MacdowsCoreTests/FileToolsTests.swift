import XCTest
@testable import MacdowsCore

final class FileToolsTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("mc-tools-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: Multi-rename

    func testMasksCounterAndCase() {
        var rule = RenameRule()
        rule.nameMask = "photo_[C]_[N1-3]"
        rule.counterStart = 5
        rule.counterStep = 5
        rule.counterDigits = 3
        rule.caseMode = .lower
        let entry = FileEntry(name: "Holiday.JPG", isDirectory: false)
        XCTAssertEqual(MultiRenamer.newName(for: entry, index: 0, folder: "/x", rule: rule), "photo_005_hol.jpg")
        XCTAssertEqual(MultiRenamer.newName(for: entry, index: 2, folder: "/x", rule: rule), "photo_015_hol.jpg")
    }

    func testSearchReplaceAndRegex() {
        var rule = RenameRule()
        rule.search = " "
        rule.replace = "-"
        XCTAssertEqual(MultiRenamer.newName(for: FileEntry(name: "a b c.txt", isDirectory: false), index: 0, folder: "/", rule: rule), "a-b-c.txt")
        rule.regex = true
        rule.search = "^(\\d+)_(.*)"
        rule.replace = "$2_$1"
        XCTAssertEqual(MultiRenamer.newName(for: FileEntry(name: "01_song.mp3", isDirectory: false), index: 0, folder: "/", rule: rule), "song.mp3_01")
    }

    func testSlices() {
        XCTAssertEqual(MultiRenamer.slice("abcdef", "2-4"), "bcd")
        XCTAssertEqual(MultiRenamer.slice("abcdef", "3"), "c")
        XCTAssertEqual(MultiRenamer.slice("abcdef", "4-"), "def")
        XCTAssertEqual(MultiRenamer.slice("abcdef", "-2"), "ef")
        XCTAssertEqual(MultiRenamer.slice("ab", "2-9"), "b")
    }

    func testProblemsAndSwapSteps() {
        let problems = MultiRenamer.problems(old: ["a", "b", "c"], new: ["x", "x", "d"], others: ["d", "e"])
        XCTAssertEqual(problems[0], "duplicate")
        XCTAssertEqual(problems[1], "duplicate")
        XCTAssertEqual(problems[2], "exists")
        // A swap goes through temporary names, so nothing is overwritten.
        let steps = MultiRenamer.steps(old: ["1.txt", "2.txt"], new: ["2.txt", "1.txt"])
        XCTAssertEqual(steps.count, 4)
        XCTAssertEqual(steps.last?.to, "1.txt")
        XCTAssertEqual(MultiRenamer.steps(old: ["a", "b"], new: ["c", "b"]).count, 1)
    }

    func testSwapOnDisk() throws {
        try "one".write(to: folder.appendingPathComponent("1.txt"), atomically: true, encoding: .utf8)
        try "two".write(to: folder.appendingPathComponent("2.txt"), atomically: true, encoding: .utf8)
        let source = LocalSource()
        for step in MultiRenamer.steps(old: ["1.txt", "2.txt"], new: ["2.txt", "1.txt"]) {
            try source.rename(from: folder.appendingPathComponent(step.from).path, to: folder.appendingPathComponent(step.to).path)
        }
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("1.txt"), encoding: .utf8), "two")
    }

    // MARK: Split and join

    func testSplitAndJoinKeepTheBytes() throws {
        let data = Data((0..<250_000).map { UInt8($0 % 251) })
        let file = folder.appendingPathComponent("big.bin")
        try data.write(to: file)
        let parts = folder.appendingPathComponent("parts")
        try FileManager.default.createDirectory(at: parts, withIntermediateDirectories: true)
        let made = try FileSplitter.split(file, partSize: 100_000, into: parts)
        XCTAssertEqual(made.map(\.lastPathComponent), ["big.bin.001", "big.bin.002", "big.bin.003", "big.bin.crc"])
        let out = folder.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let result = try FileSplitter.join(from: parts.appendingPathComponent("big.bin.001"), into: out)
        XCTAssertEqual(result.verified, true)
        XCTAssertEqual(try Data(contentsOf: result.target), data)
    }

    func testJoinNoticesADamagedPart() throws {
        let file = folder.appendingPathComponent("a.txt")
        try Data(repeating: 65, count: 3000).write(to: file)
        _ = try FileSplitter.split(file, partSize: 1000, into: folder)
        try Data(repeating: 66, count: 1000).write(to: folder.appendingPathComponent("a.txt.002"))
        try FileManager.default.removeItem(at: file)
        XCTAssertEqual(try FileSplitter.join(from: folder.appendingPathComponent("a.txt.001"), into: folder).verified, false)
    }

    func testCRC32() {
        XCTAssertEqual(CRC32.update(0, Data("123456789".utf8)), 0xCBF43926)
    }

    // MARK: Sync

    func testSyncFindsWhatToCopy() throws {
        let left = folder.appendingPathComponent("L"), right = folder.appendingPathComponent("R")
        for dir in [left, right, left.appendingPathComponent("only"), left.appendingPathComponent("both"), right.appendingPathComponent("both")] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let old = Date(timeIntervalSince1970: 1_600_000_000), new = Date(timeIntervalSince1970: 1_700_000_000)
        func write(_ url: URL, _ text: String, _ date: Date) throws {
            try text.write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        }
        try write(left.appendingPathComponent("same.txt"), "x", old)
        try write(right.appendingPathComponent("same.txt"), "x", old)
        try write(left.appendingPathComponent("newer.txt"), "new", new)
        try write(right.appendingPathComponent("newer.txt"), "old", old)
        try write(right.appendingPathComponent("rightonly.txt"), "r", old)
        try write(left.appendingPathComponent("only/inside.txt"), "i", old)
        try write(left.appendingPathComponent("both/deep.txt"), "d", new)
        let source = LocalSource()
        let flat = try FolderSync.compare(left: source, leftPath: left.path, right: source, rightPath: right.path, recursive: false, ignoreDates: false, tolerance: 2)
        let actions = Dictionary(uniqueKeysWithValues: flat.map { ($0.relative, $0.action) })
        XCTAssertEqual(actions["same.txt"], .same)
        XCTAssertEqual(actions["newer.txt"], .toRight)
        XCTAssertEqual(actions["rightonly.txt"], .toLeft)
        XCTAssertEqual(actions["only"], .toRight)
        XCTAssertEqual(actions["only/inside.txt"], .toRight)
        XCTAssertNil(actions["both/deep.txt"])
        let deep = try FolderSync.compare(left: source, leftPath: left.path, right: source, rightPath: right.path, recursive: true, ignoreDates: false, tolerance: 2)
        XCTAssertEqual(deep.first { $0.relative == "both/deep.txt" }?.action, .toRight)

        let plan = FolderSync.plan(deep, toRight: true, leftPath: left.path, rightPath: right.path)
        XCTAssertEqual(plan.directoriesToCreate, [right.appendingPathComponent("only").path])
        XCTAssertEqual(Set(plan.files.map(\.relative)), ["newer.txt", "only/inside.txt", "both/deep.txt"])
    }

    func testPermissionsText() {
        XCTAssertEqual(Permissions.mode(from: "drwxr-xr-x"), 0o755)
        XCTAssertEqual(Permissions.mode(from: "-rw-r--r--"), 0o644)
        XCTAssertEqual(Permissions.text(0o640), "rw-r-----")
        XCTAssertNil(Permissions.mode(from: "abc"))
    }

    func testNameMatcherMasks() {
        let matcher = NameMatcher("*.jpg;*.png", caseSensitive: false)
        XCTAssertTrue(matcher.matches("A.JPG"))
        XCTAssertFalse(matcher.matches("a.gif"))
    }
}
