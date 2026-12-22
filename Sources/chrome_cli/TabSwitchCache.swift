import AppKit
import Foundation

struct TabSwitchCache {
    static let maxAgeSeconds: TimeInterval = 24 * 60 * 60
    private static let cacheSchemaVersion = "v4"
    private let fileManager: FileManager
    private let cacheFileURL: URL
    private let browserPidProvider: () -> Int32?
    private let now: () -> Date

    init(
        bundleId: String,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        fileManager: FileManager = .default,
        browserPidProvider: (() -> Int32?)? = nil,
        now: @escaping () -> Date = { Date() }
    ) {
        self.fileManager = fileManager
        self.browserPidProvider = browserPidProvider ?? {
            NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).first?.processIdentifier
        }
        self.now = now

        let rootPath: String
        if let xdg = environment["XDG_CACHE_HOME"], !xdg.isEmpty {
            rootPath = xdg
        } else if let home = environment["HOME"], !home.isEmpty {
            rootPath = (home as NSString).appendingPathComponent(".cache")
        } else {
            rootPath = NSTemporaryDirectory()
        }

        let cacheDirectory = URL(fileURLWithPath: rootPath, isDirectory: true)
            .appendingPathComponent("chrome-cli", isDirectory: true)

        let safeBundleId = Self.safePathComponent(bundleId)
        self.cacheFileURL = cacheDirectory.appendingPathComponent("tabs-switch-\(Self.cacheSchemaVersion)-\(safeBundleId).tsv")
    }

    var fileURL: URL {
        cacheFileURL
    }

    func ageLabel() -> String {
        guard fileManager.fileExists(atPath: cacheFileURL.path) else {
            return "never"
        }

        guard let elapsedSeconds = ageSeconds() else {
            return "unknown"
        }
        return Self.relativeAgeLabel(seconds: elapsedSeconds)
    }

    private func ageSeconds() -> Int? {
        guard let header = readHeader() else {
            return nil
        }

        let elapsed = now().timeIntervalSince(header.writtenAt)
        guard elapsed.isFinite, elapsed >= Double(Int.min), elapsed < Double(Int.max) else {
            return nil
        }
        return Int(elapsed)
    }

    private func readHeader() -> Header? {
        guard let handle = try? FileHandle(forReadingFrom: cacheFileURL) else {
            return nil
        }
        defer { try? handle.close() }

        guard let data = try? handle.read(upToCount: 512), !data.isEmpty else {
            return nil
        }

        let lineEnd = data.firstIndex { $0 == 0x0A || $0 == 0x0D }
        let headerData = lineEnd.map { Data(data[..<$0]) } ?? data
        guard let line = String(data: headerData, encoding: .utf8) else {
            return nil
        }
        return Self.parseHeader(line)
    }

    static func relativeAgeLabel(seconds: Int) -> String {
        if seconds <= 4 {
            return "just now"
        }

        if seconds < 60 {
            return "\(seconds)s ago"
        }

        let minutes = seconds / 60
        if minutes < 60 {
            return "\(minutes)m ago"
        }

        let hours = minutes / 60
        if hours < 24 {
            return "\(hours)h ago"
        }

        let days = hours / 24
        if days < 30 {
            return "\(days)d ago"
        }

        let months = days / 30
        if days < 365 {
            return "\(months)mo ago"
        }

        let years = days / 365
        return "\(years)y ago"
    }

    func readRows() throws -> [TabSwitchRow] {
        guard fileManager.fileExists(atPath: cacheFileURL.path) else {
            return []
        }

        let content = try String(contentsOf: cacheFileURL, encoding: .utf8)
        let lines = content.split(whereSeparator: \.isNewline)
        guard let first = lines.first, let header = Self.parseHeader(String(first)) else {
            return []
        }

        guard let currentPid = browserPidProvider() else {
            return []
        }
        let age = now().timeIntervalSince(header.writtenAt)
        guard header.browserPid == currentPid, age >= 0, age <= Self.maxAgeSeconds else {
            return []
        }

        return lines.dropFirst().compactMap { TabSwitchRow.parse(tsvLine: String($0)) }
    }

    func writeRows(_ rows: [TabSwitchRow]) throws {
        let directory = cacheFileURL.deletingLastPathComponent()
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)

        let pid = browserPidProvider().map(String.init) ?? "-"
        let header = "# chrome-cli cache \(Self.cacheSchemaVersion)\tpid=\(pid)\twrittenAt=\(now().timeIntervalSince1970)"
        let payload = ([header] + rows.map(\.tsvLine)).joined(separator: "\n") + "\n"
        try payload.write(to: cacheFileURL, atomically: true, encoding: .utf8)
    }

    private struct Header {
        let browserPid: Int32?
        let writtenAt: Date
    }

    private static func parseHeader(_ line: String) -> Header? {
        let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
        guard
            fields.count == 3,
            fields[0] == "# chrome-cli cache \(cacheSchemaVersion)",
            fields[1].hasPrefix("pid="),
            fields[2].hasPrefix("writtenAt=")
        else {
            return nil
        }

        let rawPid = fields[1].dropFirst("pid=".count)
        let browserPid: Int32?
        if rawPid == "-" {
            browserPid = nil
        } else {
            guard let parsedPid = Int32(rawPid) else {
                return nil
            }
            browserPid = parsedPid
        }

        guard
            let epoch = TimeInterval(String(fields[2].dropFirst("writtenAt=".count))),
            epoch.isFinite
        else {
            return nil
        }
        return Header(browserPid: browserPid, writtenAt: Date(timeIntervalSince1970: epoch))
    }

    private static func safePathComponent(_ value: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
        return value.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }.map(String.init).joined()
    }
}
