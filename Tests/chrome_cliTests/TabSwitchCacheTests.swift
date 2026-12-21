@testable import chrome_cli
import XCTest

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
