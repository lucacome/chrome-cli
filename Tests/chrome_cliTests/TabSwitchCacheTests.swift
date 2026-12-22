import XCTest
@testable import chrome_cli

final class TabSwitchCacheTests: XCTestCase {
    func testRejectsCacheFromDifferentBrowserPid() throws {
        let temp = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: temp) }

        let writtenAt = Date(timeIntervalSince1970: 1_000)
        let writer = TabSwitchCache(
            bundleId: "com.brave.Browser",
            environment: ["XDG_CACHE_HOME": temp.path],
            browserPidProvider: { 101 },
            now: { writtenAt }
        )
        try writer.writeRows([sampleRow])

        let reader = TabSwitchCache(
            bundleId: "com.brave.Browser",
            environment: ["XDG_CACHE_HOME": temp.path],
            browserPidProvider: { 202 },
            now: { writtenAt.addingTimeInterval(60) }
        )
        XCTAssertTrue(try reader.readRows().isEmpty)
    }

    func testRejectsExpiredCache() throws {
        let temp = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: temp) }

        let writtenAt = Date(timeIntervalSince1970: 1_000)
        let writer = TabSwitchCache(
            bundleId: "com.brave.Browser",
            environment: ["XDG_CACHE_HOME": temp.path],
            browserPidProvider: { 101 },
            now: { writtenAt }
        )
        try writer.writeRows([sampleRow])

        let reader = TabSwitchCache(
            bundleId: "com.brave.Browser",
            environment: ["XDG_CACHE_HOME": temp.path],
            browserPidProvider: { 101 },
            now: { writtenAt.addingTimeInterval(TabSwitchCache.maxAgeSeconds + 1) }
        )
        XCTAssertTrue(try reader.readRows().isEmpty)
    }

    func testRejectsFutureDatedCache() throws {
        let temp = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: temp) }

        let writtenAt = Date(timeIntervalSince1970: 1_000)
        let writer = TabSwitchCache(
            bundleId: "com.brave.Browser",
            environment: ["XDG_CACHE_HOME": temp.path],
            browserPidProvider: { 101 },
            now: { writtenAt }
        )
        try writer.writeRows([sampleRow])

        let reader = TabSwitchCache(
            bundleId: "com.brave.Browser",
            environment: ["XDG_CACHE_HOME": temp.path],
            browserPidProvider: { 101 },
            now: { writtenAt.addingTimeInterval(-1) }
        )
        XCTAssertTrue(try reader.readRows().isEmpty)
    }

    func testRejectsCacheWhenCurrentBrowserPidIsMissing() throws {
        let temp = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: temp) }

        let writtenAt = Date(timeIntervalSince1970: 1_000)
        let writer = TabSwitchCache(
            bundleId: "com.brave.Browser",
            environment: ["XDG_CACHE_HOME": temp.path],
            browserPidProvider: { nil },
            now: { writtenAt }
        )
        try writer.writeRows([sampleRow])

        let reader = TabSwitchCache(
            bundleId: "com.brave.Browser",
            environment: ["XDG_CACHE_HOME": temp.path],
            browserPidProvider: { nil },
            now: { writtenAt.addingTimeInterval(60) }
        )
        XCTAssertTrue(try reader.readRows().isEmpty)
    }

    func testAcceptsFreshCacheFromSamePid() throws {
        let temp = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: temp) }

        let writtenAt = Date(timeIntervalSince1970: 1_000)
        let writer = TabSwitchCache(
            bundleId: "com.brave.Browser",
            environment: ["XDG_CACHE_HOME": temp.path],
            browserPidProvider: { 101 },
            now: { writtenAt }
        )
        try writer.writeRows([sampleRow])

        let reader = TabSwitchCache(
            bundleId: "com.brave.Browser",
            environment: ["XDG_CACHE_HOME": temp.path],
            browserPidProvider: { 101 },
            now: { writtenAt.addingTimeInterval(60) }
        )
        XCTAssertEqual(try reader.readRows(), [sampleRow])
    }

    func testCacheAgeLabelReportsNeverUnknownAndRelativeAge() throws {
        let temp = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: temp) }

        let writtenAt = Date(timeIntervalSince1970: 1_000)
        let writer = TabSwitchCache(
            bundleId: "com.brave.Browser",
            environment: ["XDG_CACHE_HOME": temp.path],
            browserPidProvider: { 101 },
            now: { writtenAt }
        )
        XCTAssertEqual(writer.ageLabel(), "never")

        try writer.writeRows([
            TabSwitchRow(compositeId: "1:10", windowId: 1, tabId: 10, display: "Tab", url: "https://example.com")
        ])

        let reader = TabSwitchCache(
            bundleId: "com.brave.Browser",
            environment: ["XDG_CACHE_HOME": temp.path],
            browserPidProvider: { 101 },
            now: { writtenAt.addingTimeInterval(42) }
        )
        XCTAssertEqual(reader.ageLabel(), "42s ago")

        let malformedHeaders = [
            "not a cache header\n",
            "# chrome-cli cache v4\tpid=101\twrittenAt=inf\n",
            "# chrome-cli cache v4\tpid=101\twrittenAt=nan\n",
            "# chrome-cli cache v4\tpid=101\twrittenAt=1e300\n",
            "# chrome-cli cache v4\tpid=101\twrittenAt=-1e300\n",
        ]
        for header in malformedHeaders {
            try header.write(to: reader.fileURL, atomically: true, encoding: .utf8)
            XCTAssertEqual(reader.ageLabel(), "unknown", header)
        }
    }

    func testAgeLabelReadsOnlyHeaderLine() throws {
        let temp = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: temp) }

        let writtenAt = Date(timeIntervalSince1970: 1_000)
        let writer = TabSwitchCache(
            bundleId: "com.brave.Browser",
            environment: ["XDG_CACHE_HOME": temp.path],
            browserPidProvider: { 101 },
            now: { writtenAt }
        )
        try writer.writeRows([])

        let handle = try FileHandle(forWritingTo: writer.fileURL)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data([0xFF, 0xFE]))

        let reader = TabSwitchCache(
            bundleId: "com.brave.Browser",
            environment: ["XDG_CACHE_HOME": temp.path],
            browserPidProvider: { 101 },
            now: { writtenAt.addingTimeInterval(42) }
        )
        XCTAssertEqual(reader.ageLabel(), "42s ago")
    }

    func testRelativeAgeLabelFormatsExpectedUnits() {
        XCTAssertEqual(TabSwitchCache.relativeAgeLabel(seconds: -3), "just now")
        XCTAssertEqual(TabSwitchCache.relativeAgeLabel(seconds: 4), "just now")
        XCTAssertEqual(TabSwitchCache.relativeAgeLabel(seconds: 42), "42s ago")
        XCTAssertEqual(TabSwitchCache.relativeAgeLabel(seconds: 60), "1m ago")
        XCTAssertEqual(TabSwitchCache.relativeAgeLabel(seconds: 3_599), "59m ago")
        XCTAssertEqual(TabSwitchCache.relativeAgeLabel(seconds: 3_600), "1h ago")
        XCTAssertEqual(TabSwitchCache.relativeAgeLabel(seconds: 86_400), "1d ago")
        XCTAssertEqual(TabSwitchCache.relativeAgeLabel(seconds: 2_592_000), "1mo ago")
        XCTAssertEqual(TabSwitchCache.relativeAgeLabel(seconds: 31_104_000), "12mo ago")
        XCTAssertEqual(TabSwitchCache.relativeAgeLabel(seconds: 31_449_600), "12mo ago")
        XCTAssertEqual(TabSwitchCache.relativeAgeLabel(seconds: 31_536_000), "1y ago")
    }

    private var sampleRow: TabSwitchRow {
        TabSwitchRow(
            compositeId: "1:10",
            windowId: 1,
            tabId: 10,
            display: "Tab",
            url: "https://example.com"
        )
    }

    private func makeTempDirectory() throws -> URL {
        let temp = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("chrome-cli-tests-\(UUID().uuidString)", isDirectory: true)

        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        return temp
    }
}
