import Foundation

// MARK: - Multi-rename (Ctrl+M)

/// What the multi-rename tool does to each name. Masks use Windows Commander's brackets:
/// [N] name, [N2-5] its letters 2 to 5, [N3-] from the third on, [E] extension, [C] counter,
/// [Y] [M] [D] date, [h] [m] [s] time, [P] the folder the file is in.
public struct RenameRule: Equatable {
    public enum CaseMode: String, CaseIterable {
        case unchanged, lower, upper, firstUpper, words
    }

    public var nameMask = "[N]"
    public var extensionMask = "[E]"
    public var search = ""
    public var replace = ""
    public var regex = false
    public var caseMode = CaseMode.unchanged
    public var counterStart = 1
    public var counterStep = 1
    public var counterDigits = 1

    public init() {}
}

public enum MultiRenamer {
    /// The name and extension of an entry. A folder or a name like ".htaccess" has no extension.
    public static func split(_ entry: FileEntry) -> (name: String, ext: String) {
        let ns = entry.name as NSString
        let ext = ns.pathExtension
        guard !entry.isDirectory, !ext.isEmpty, ns.deletingPathExtension.isEmpty == false else { return (entry.name, "") }
        return (ns.deletingPathExtension, ext)
    }

    public static func newName(for entry: FileEntry, index: Int, folder: String, rule: RenameRule) -> String {
        let (name, ext) = split(entry)
        let counter = rule.counterStart + index * rule.counterStep
        let values: [Character: String] = [
            "N": name, "E": ext, "P": PathUtil.lastComponent(folder),
            "C": String(format: "%0\(max(1, min(10, rule.counterDigits)))d", counter),
        ]
        let date = entry.date ?? Date()
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let dates: [Character: String] = [
            "Y": String(format: "%04d", parts.year ?? 0), "M": String(format: "%02d", parts.month ?? 0), "D": String(format: "%02d", parts.day ?? 0),
            "h": String(format: "%02d", parts.hour ?? 0), "m": String(format: "%02d", parts.minute ?? 0), "s": String(format: "%02d", parts.second ?? 0),
        ]
        func expand(_ mask: String) -> String {
            var out = ""
            var rest = Substring(mask)
            while let open = rest.firstIndex(of: "[") {
                out += rest[..<open]
                guard let close = rest[open...].firstIndex(of: "]") else { break }
                let token = rest[rest.index(after: open)..<close]
                rest = rest[rest.index(after: close)...]
                guard let letter = token.first else { out += "[]"; continue }
                if let date = dates[letter], token.count == 1 {
                    out += date
                } else if let value = values[letter] {
                    out += slice(value, String(token.dropFirst()))
                } else {
                    out += "[" + token + "]"
                }
            }
            return out + rest
        }
        var result = expand(rule.nameMask)
        let newExt = expand(rule.extensionMask)
        if !newExt.isEmpty { result += "." + newExt }
        if !rule.search.isEmpty {
            if rule.regex, let expression = try? NSRegularExpression(pattern: rule.search) {
                result = expression.stringByReplacingMatches(in: result, range: NSRange(result.startIndex..., in: result), withTemplate: rule.replace)
            } else if !rule.regex {
                result = result.replacingOccurrences(of: rule.search, with: rule.replace, options: .caseInsensitive)
            }
        }
        switch rule.caseMode {
        case .unchanged: break
        case .lower: result = result.lowercased(with: Locale.current)
        case .upper: result = result.uppercased(with: Locale.current)
        case .firstUpper: result = result.prefix(1).uppercased(with: Locale.current) + result.dropFirst().lowercased(with: Locale.current)
        case .words: result = result.capitalized(with: Locale.current)
        }
        return result
    }

    /// "2-5" is letters 2 to 5, "3" the third, "3-" from the third, "-2" the last two. Empty is all.
    static func slice(_ value: String, _ range: String) -> String {
        guard !range.isEmpty else { return value }
        let letters = Array(value)
        if range.hasPrefix("-"), let count = Int(range.dropFirst()) { return String(letters.suffix(count)) }
        let pieces = range.split(separator: "-", omittingEmptySubsequences: false).map { Int($0) }
        guard let start = pieces.first ?? nil, start >= 1 else { return value }
        let from = min(letters.count, start - 1)
        let to: Int
        if pieces.count == 1 { to = min(letters.count, from + 1) } else if let end = pieces[1] { to = min(letters.count, max(from, end)) } else { to = letters.count }
        return String(letters[from..<to])
    }

    /// Why a new name cannot be used, by position, or empty when all are fine.
    /// `others` are names in the folder that are not being renamed.
    public static func problems(old: [String], new: [String], others: Set<String>) -> [Int: String] {
        var result: [Int: String] = [:]
        var seen: [String: Int] = [:]
        let taken = Set(others.map { $0.lowercased() })
        for (index, name) in new.enumerated() {
            if name.isEmpty || name == "." || name == ".." { result[index] = "empty"; continue }
            if name.contains("/") || name.contains(":") { result[index] = "invalid"; continue }
            let key = name.lowercased()
            if let first = seen[key] { result[index] = "duplicate"; result[first] = "duplicate"; continue }
            seen[key] = index
            if taken.contains(key), key != old[index].lowercased() { result[index] = "exists" }
        }
        return result
    }

    /// The renames in an order that never lands on a name still in use; a name that comes free
    /// only later (a swap, or counters moving up) goes through a temporary name first.
    public static func steps(old: [String], new: [String]) -> [(from: String, to: String)] {
        let changes = zip(old, new).filter { $0.0 != $0.1 }
        let oldNames = Set(old.map { $0.lowercased() })
        let blocked = changes.contains { pair in oldNames.contains(pair.1.lowercased()) && pair.0.lowercased() != pair.1.lowercased() }
        guard blocked else { return changes.map { ($0.0, $0.1) } }
        let tag = UUID().uuidString.prefix(8)
        let temporary = changes.enumerated().map { ".mc-rename-\(tag)-\($0.offset)" }
        return zip(changes, temporary).map { ($0.0.0, $0.1) } + zip(changes, temporary).map { ($0.1, $0.0.1) }
    }
}

// MARK: - Split and join

public enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { index in
        var value = UInt32(index)
        for _ in 0..<8 { value = value & 1 == 1 ? 0xEDB88320 ^ (value >> 1) : value >> 1 }
        return value
    }

    public static func update(_ crc: UInt32, _ data: Data) -> UInt32 {
        var value = ~crc
        data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            for byte in bytes { value = table[Int((value ^ UInt32(byte)) & 0xFF)] ^ (value >> 8) }
        }
        return ~value
    }
}

/// Cuts a file into numbered parts (name.001, name.002…) with a name.crc file, as Windows Commander does,
/// and puts them back together, checking the size and CRC when the .crc file is there.
public enum FileSplitter {
    static let chunk = 1 << 20

    public struct JoinResult: Equatable {
        public var target: URL
        /// Nil when there was no .crc file to check against.
        public var verified: Bool?
    }

    /// `progress` gets bytes done and returns false to stop.
    @discardableResult
    public static func split(_ file: URL, partSize: Int64, into folder: URL, progress: (Int64) -> Bool = { _ in true }) throws -> [URL] {
        guard partSize > 0 else { throw MCError("Part size must be above zero") }
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        let name = file.lastPathComponent
        var parts: [URL] = []
        var crc: UInt32 = 0
        var total: Int64 = 0
        var finished = false
        while !finished {
            let part = folder.appendingPathComponent(String(format: "%@.%03d", name, parts.count + 1))
            if FileManager.default.fileExists(atPath: part.path) { throw MCError("\(part.lastPathComponent) already exists") }
            FileManager.default.createFile(atPath: part.path, contents: nil)
            let output = try FileHandle(forWritingTo: part)
            parts.append(part)
            var written: Int64 = 0
            while written < partSize {
                let wanted = Int(min(Int64(chunk), partSize - written))
                guard let data = try input.read(upToCount: wanted), !data.isEmpty else { finished = true; break }
                try output.write(contentsOf: data)
                crc = CRC32.update(crc, data)
                written += Int64(data.count)
                total += Int64(data.count)
                guard progress(total) else {
                    try? output.close()
                    parts.forEach { try? FileManager.default.removeItem(at: $0) }
                    throw MCError("Cancelled", isCancelled: true)
                }
            }
            try output.close()
            if written == 0 {
                // The file ended exactly at a part border: the empty last part is not needed.
                try? FileManager.default.removeItem(at: part)
                parts.removeLast()
                finished = true
            }
            if parts.count > 999 { throw MCError("More than 999 parts: choose a bigger part size") }
        }
        let info = "filename=\(name)\r\nsize=\(total)\r\ncrc32=\(String(format: "%08X", crc))\r\n"
        let crcFile = folder.appendingPathComponent(name + ".crc")
        try Data(info.utf8).write(to: crcFile)
        return parts + [crcFile]
    }

    /// name.001 → every part after it that exists, in order.
    public static func parts(from first: URL) -> [URL] {
        let ext = first.pathExtension
        guard ext.count == 3, Int(ext) != nil else { return [] }
        let base = first.deletingPathExtension()
        var result: [URL] = []
        var number = 1
        while true {
            let part = base.appendingPathExtension(String(format: "%03d", number))
            guard FileManager.default.fileExists(atPath: part.path) else { break }
            result.append(part)
            number += 1
        }
        return result
    }

    /// The file name, size and CRC written by `split`, or nil when there is no .crc file.
    public static func info(for first: URL) -> (name: String, size: Int64, crc: UInt32)? {
        let crcFile = first.deletingPathExtension().appendingPathExtension("crc")
        guard let text = try? String(contentsOf: crcFile, encoding: .utf8) ?? String(contentsOf: crcFile, encoding: .isoLatin1) else { return nil }
        var fields: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let pair = line.split(separator: "=", maxSplits: 1)
            if pair.count == 2 { fields[pair[0].lowercased().trimmingCharacters(in: .whitespaces)] = pair[1].trimmingCharacters(in: .whitespaces) }
        }
        guard let name = fields["filename"], let size = Int64(fields["size"] ?? ""), let crc = UInt32(fields["crc32"] ?? "", radix: 16) else { return nil }
        return ((name as NSString).lastPathComponent, size, crc)
    }

    /// Joins name.001, name.002… into `folder`, under the name in the .crc file or the parts' own name.
    public static func join(from first: URL, into folder: URL, progress: (Int64) -> Bool = { _ in true }) throws -> JoinResult {
        let parts = parts(from: first)
        guard !parts.isEmpty else { throw MCError("\(first.lastPathComponent) is not a part like name.001") }
        let info = info(for: first)
        let target = folder.appendingPathComponent(info?.name ?? first.deletingPathExtension().lastPathComponent)
        if FileManager.default.fileExists(atPath: target.path) { throw MCError("\(target.lastPathComponent) already exists") }
        FileManager.default.createFile(atPath: target.path, contents: nil)
        var success = false
        defer { if !success { try? FileManager.default.removeItem(at: target) } }
        let output = try FileHandle(forWritingTo: target)
        var crc: UInt32 = 0
        var total: Int64 = 0
        for part in parts {
            let input = try FileHandle(forReadingFrom: part)
            defer { try? input.close() }
            while let data = try input.read(upToCount: chunk), !data.isEmpty {
                try output.write(contentsOf: data)
                crc = CRC32.update(crc, data)
                total += Int64(data.count)
                guard progress(total) else { try? output.close(); throw MCError("Cancelled", isCancelled: true) }
            }
        }
        try output.close()
        success = true
        guard let info else { return JoinResult(target: target, verified: nil) }
        return JoinResult(target: target, verified: info.size == total && info.crc == crc)
    }
}

// MARK: - Synchronize folders

public struct SyncItem: Equatable {
    public enum Action: String, Equatable {
        /// Same size, and the same time when times are compared.
        case same
        case toRight, toLeft
        /// Different, and nothing says which one is newer.
        case unsure
        /// Left out by hand.
        case skip
    }

    public var relative: String
    public var isDirectory: Bool
    public var left: FileEntry?
    public var right: FileEntry?
    public var action: Action
}

public enum FolderSync {
    /// Compares two folders. Folders that exist on one side only are walked so their files are listed;
    /// folders on both sides are only compared inside when `recursive` is on.
    public static func compare(left: FileSource, leftPath: String, right: FileSource, rightPath: String, recursive: Bool, ignoreDates: Bool, tolerance: TimeInterval, showHidden: Bool = true, isCancelled: () -> Bool = { false }) throws -> [SyncItem] {
        var items: [SyncItem] = []
        try walk(left, leftPath, right, rightPath, prefix: "", depth: 0, recursive: recursive, ignoreDates: ignoreDates, tolerance: tolerance, showHidden: showHidden, isCancelled: isCancelled, into: &items)
        return items
    }

    private static func walk(_ left: FileSource?, _ leftPath: String, _ right: FileSource?, _ rightPath: String, prefix: String, depth: Int, recursive: Bool, ignoreDates: Bool, tolerance: TimeInterval, showHidden: Bool, isCancelled: () -> Bool, into items: inout [SyncItem]) throws {
        guard depth < 64 else { throw MCError("Folder structure is too deep: \(prefix)") }
        if isCancelled() { throw MCError("Cancelled", isCancelled: true) }
        let visible = { (entry: FileEntry) in entry.name != "." && entry.name != ".." && (showHidden || !entry.isHidden) }
        let leftEntries = try left?.list(leftPath).filter(visible) ?? []
        let rightEntries = try right?.list(rightPath).filter(visible) ?? []
        var rightByName: [String: FileEntry] = [:]
        for entry in rightEntries { rightByName[entry.name] = entry }
        var names = leftEntries.map(\.name)
        let leftNames = Set(names)
        names += rightEntries.map(\.name).filter { !leftNames.contains($0) }
        let leftByName = Dictionary(leftEntries.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        for name in names.sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }) {
            let l = leftByName[name], r = rightByName[name]
            let relative = prefix + name
            let isDirectory = (l ?? r)?.isDirectory == true && !((l ?? r)?.isSymlink ?? false)
            if let l, let r, l.isDirectory != r.isDirectory {
                // A file on one side and a folder on the other: never replaced by itself.
                items.append(SyncItem(relative: relative, isDirectory: false, left: l, right: r, action: .unsure))
                continue
            }
            if isDirectory {
                if l != nil, r != nil {
                    guard recursive else { continue }
                    try walk(left, PathUtil.join(leftPath, name), right, PathUtil.join(rightPath, name), prefix: relative + "/", depth: depth + 1, recursive: recursive, ignoreDates: ignoreDates, tolerance: tolerance, showHidden: showHidden, isCancelled: isCancelled, into: &items)
                } else {
                    items.append(SyncItem(relative: relative, isDirectory: true, left: l, right: r, action: l != nil ? .toRight : .toLeft))
                    try walk(l != nil ? left : nil, PathUtil.join(leftPath, name), r != nil ? right : nil, PathUtil.join(rightPath, name), prefix: relative + "/", depth: depth + 1, recursive: true, ignoreDates: ignoreDates, tolerance: tolerance, showHidden: showHidden, isCancelled: isCancelled, into: &items)
                }
                continue
            }
            items.append(SyncItem(relative: relative, isDirectory: false, left: l, right: r, action: decide(l, r, ignoreDates: ignoreDates, tolerance: tolerance)))
        }
    }

    static func decide(_ left: FileEntry?, _ right: FileEntry?, ignoreDates: Bool, tolerance: TimeInterval) -> SyncItem.Action {
        guard let left else { return .toLeft }
        guard let right else { return .toRight }
        let sameSize = left.size == right.size
        guard !ignoreDates, let leftDate = left.date, let rightDate = right.date else { return sameSize ? .same : .unsure }
        let difference = leftDate.timeIntervalSince(rightDate)
        if abs(difference) <= tolerance { return sameSize ? .same : .unsure }
        return difference > 0 ? .toRight : .toLeft
    }

    /// The copy jobs for one direction: folders to make first, then the files.
    public static func plan(_ items: [SyncItem], toRight: Bool, leftPath: String, rightPath: String) -> TransferPlan {
        var plan = TransferPlan()
        let wanted: SyncItem.Action = toRight ? .toRight : .toLeft
        let from = toRight ? leftPath : rightPath, to = toRight ? rightPath : leftPath
        for item in items where item.action == wanted {
            let destination = PathUtil.join(to, item.relative)
            if item.isDirectory {
                plan.directoriesToCreate.append(destination)
            } else {
                let size = (toRight ? item.left : item.right)?.size ?? 0
                plan.files.append(TransferFile(relative: item.relative, source: PathUtil.join(from, item.relative), destination: destination, size: size))
            }
        }
        return plan
    }
}

// MARK: - Attributes

/// Sources that can change permissions (chmod). FTP servers do it with SITE CHMOD, which some refuse.
public protocol PermissionChanging: AnyObject {
    func setPermissions(_ path: String, mode: Int) throws
}

extension LocalSource: PermissionChanging {
    public func setPermissions(_ path: String, mode: Int) throws {
        try FileManager.default.setAttributes([.posixPermissions: NSNumber(value: mode)], ofItemAtPath: path)
    }

    public func setModificationDate(_ path: String, date: Date) throws {
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: path)
    }
}

public enum Permissions {
    /// "rwxr-xr-x" or "drwxr-xr-x" → 0o755. Nil when it cannot be read.
    public static func mode(from text: String?) -> Int? {
        guard var text, text.count >= 9 else { return nil }
        if text.count >= 10 { text = String(text.dropFirst(text.count - 9)) }
        var mode = 0
        for (index, character) in text.enumerated() {
            let bit = 1 << (8 - index)
            switch character {
            case "r", "w", "x", "s", "t": mode |= bit
            case "-", "S", "T": break
            default: return nil
            }
        }
        return mode
    }

    public static func text(_ mode: Int) -> String {
        let letters = Array("rwxrwxrwx")
        return String((0..<9).map { mode & (1 << (8 - $0)) != 0 ? letters[$0] : "-" })
    }
}
