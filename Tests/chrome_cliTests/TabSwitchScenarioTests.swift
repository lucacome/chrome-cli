import XCTest
@testable import chrome_cli

final class TabSwitchScenarioTests: XCTestCase {
    func testEmitsCachedRowsOnlyWhenCacheExists() throws {
        let temp = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: temp) }

        let cache = TabSwitchCache(
            bundleId: "com.brave.Browser",
            environment: ["XDG_CACHE_HOME": temp.path],
            browserPidProvider: { 101 }
        )

        let cachedRows = [
            TabSwitchRow(
                compositeId: "1:10",
                windowId: 1,
                tabId: 10,
                display: "[1:10] Cached One — https://one",
                url: "https://one"
            ),
            TabSwitchRow(
                compositeId: "1:11",
                windowId: 1,
                tabId: 11,
                display: "[1:11] Cached Two — https://two",
                url: "https://two"
            ),
        ]
        try cache.writeRows(cachedRows)

        let service = SwitchSourceService(
            streamedTabs: [
                TabRecord(windowId: 1, windowName: "W", tabId: 10, title: "Fresh One", url: "https://one-fresh"),
                TabRecord(windowId: 2, windowName: "W", tabId: 20, title: "Fresh Three", url: "https://three"),
            ]
        )

        var emitted: [String] = []
        let scenario = TabSwitchScenario(service: service, cache: cache) { line in
            emitted.append(line)
        }

        try scenario.emitRows(mode: .all, live: false)

        XCTAssertEqual(emitted.count, 2)
        XCTAssertEqual(TabSwitchRow.parse(tsvLine: emitted[0])?.compositeId, "1:10")
        XCTAssertEqual(TabSwitchRow.parse(tsvLine: emitted[1])?.compositeId, "1:11")
    }

    func testLiveWritesFreshCacheInStableStreamOrder() throws {
        let temp = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: temp) }

        let cache = TabSwitchCache(
            bundleId: "com.brave.Browser",
            environment: ["XDG_CACHE_HOME": temp.path],
            browserPidProvider: { 101 }
        )

        let service = SwitchSourceService(
            streamedTabs: [
                TabRecord(windowId: 9, windowName: "W", tabId: 1, title: "A", url: "https://a"),
                TabRecord(windowId: 9, windowName: "W", tabId: 2, title: "B", url: "https://b"),
            ]
        )

        let scenario = TabSwitchScenario(service: service, cache: cache) { _ in }
        try scenario.emitRows(mode: .all, live: true)

        let persisted = try cache.readRows()
        XCTAssertEqual(persisted.map(\ .compositeId), ["9:1", "9:2"])
    }

    func testEmptyCacheEmitsNothingWithoutLiveScan() throws {
        let temp = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: temp) }

        let cache = TabSwitchCache(
            bundleId: "com.brave.Browser",
            environment: ["XDG_CACHE_HOME": temp.path],
            browserPidProvider: { 101 }
        )
        let service = SwitchSourceService(
            streamedTabs: [
                TabRecord(windowId: 9, windowName: "W", tabId: 1, title: "A", url: "https://a"),
            ]
        )

        var emitted: [String] = []
        let scenario = TabSwitchScenario(service: service, cache: cache) { line in
            emitted.append(line)
        }
        try scenario.emitRows(mode: .all, live: false)

        XCTAssertTrue(emitted.isEmpty)
        XCTAssertEqual(service.streamCalls, 0)
        XCTAssertTrue(try cache.readRows().isEmpty)
    }

    func testRefreshCacheWritesFreshRows() throws {
        let temp = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: temp) }

        let cache = TabSwitchCache(
            bundleId: "com.brave.Browser",
            environment: ["XDG_CACHE_HOME": temp.path],
            browserPidProvider: { 101 }
        )

        try cache.writeRows([
            TabSwitchRow(compositeId: "1:1", windowId: 1, tabId: 1, display: "old", url: "https://old")
        ])

        let service = SwitchSourceService(
            streamedTabs: [
                TabRecord(windowId: 7, windowName: "W", tabId: 3, title: "C", url: "https://c"),
                TabRecord(windowId: 7, windowName: "W", tabId: 4, title: "D", url: "https://d"),
            ]
        )

        let scenario = TabSwitchScenario(service: service, cache: cache) { _ in }
        try scenario.refreshCache()

        let persisted = try cache.readRows()
        XCTAssertEqual(persisted.map(\ .compositeId), ["7:3", "7:4"])
    }

    func testLiveSourceEmitsLiveRowsOnlyWithoutCachedPrelude() throws {
        let temp = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: temp) }

        let cache = TabSwitchCache(
            bundleId: "com.brave.Browser",
            environment: ["XDG_CACHE_HOME": temp.path],
            browserPidProvider: { 101 }
        )

        try cache.writeRows([
            TabSwitchRow(compositeId: "1:1", windowId: 1, tabId: 1, display: "old", url: "https://old")
        ])

        let service = SwitchSourceService(
            streamedTabs: [
                TabRecord(windowId: 2, windowName: "W", tabId: 2, title: "Fresh", url: "https://fresh")
            ]
        )

        var emitted: [String] = []
        let scenario = TabSwitchScenario(service: service, cache: cache) { line in
            emitted.append(line)
        }

        try scenario.emitRows(mode: .all, live: true)

        XCTAssertEqual(emitted.count, 1)
        XCTAssertEqual(TabSwitchRow.parse(tsvLine: emitted[0])?.compositeId, "2:2")

        let persisted = try cache.readRows()
        XCTAssertEqual(persisted.map(\ .compositeId), ["2:2"])
    }

    func testDuplicateSourceEmitsDuplicateRowsFromCacheFirst() throws {
        let temp = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: temp) }

        let cache = TabSwitchCache(
            bundleId: "com.brave.Browser",
            environment: ["XDG_CACHE_HOME": temp.path],
            browserPidProvider: { 101 }
        )

        try cache.writeRows([
            TabSwitchRow(compositeId: "1:1", windowId: 1, tabId: 1, display: "Cached A", url: "https://example.com/page#one"),
            TabSwitchRow(compositeId: "1:2", windowId: 1, tabId: 2, display: "Cached B", url: "https://example.com/page#two"),
            TabSwitchRow(compositeId: "1:3", windowId: 1, tabId: 3, display: "Cached C", url: "https://example.com/page?state=1"),
        ])

        let service = SwitchSourceService(
            streamedTabs: [
                TabRecord(windowId: 2, windowName: "W", tabId: 1, title: "Fresh A", url: "https://fresh.example/a"),
                TabRecord(windowId: 2, windowName: "W", tabId: 2, title: "Fresh B", url: "https://fresh.example/a"),
            ]
        )

        var emitted: [String] = []
        let scenario = TabSwitchScenario(service: service, cache: cache) { line in
            emitted.append(line)
        }

        try scenario.emitRows(mode: .duplicates, live: false)

        XCTAssertEqual(emitted.compactMap { TabSwitchRow.parse(tsvLine: $0)?.compositeId }, ["1:1", "1:2"])
    }

    func testDuplicateSourceFallsBackToLiveRowsWhenCacheIsEmpty() throws {
        let temp = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: temp) }

        let cache = TabSwitchCache(
            bundleId: "com.brave.Browser",
            environment: ["XDG_CACHE_HOME": temp.path],
            browserPidProvider: { 101 }
        )

        let service = SwitchSourceService(
            streamedTabs: [
                TabRecord(windowId: 3, windowName: "W", tabId: 1, title: "A", url: "https://example.com/page#one"),
                TabRecord(windowId: 3, windowName: "W", tabId: 2, title: "B", url: "https://example.com/page#two"),
                TabRecord(windowId: 3, windowName: "W", tabId: 3, title: "C", url: "https://example.com/page?state=1"),
                TabRecord(windowId: 3, windowName: "W", tabId: 4, title: "D", url: ""),
                TabRecord(windowId: 3, windowName: "W", tabId: 5, title: "E", url: ""),
            ]
        )

        var emitted: [String] = []
        let scenario = TabSwitchScenario(service: service, cache: cache) { line in
            emitted.append(line)
        }

        try scenario.emitRows(mode: .duplicates, live: false)

        XCTAssertEqual(emitted.compactMap { TabSwitchRow.parse(tsvLine: $0)?.compositeId }, ["3:1", "3:2"])
    }

    func testLiveDuplicateSourceRefreshesAllRowsInCacheWhileEmittingDuplicates() throws {
        let temp = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: temp) }

        let cache = TabSwitchCache(
            bundleId: "com.brave.Browser",
            environment: ["XDG_CACHE_HOME": temp.path],
            browserPidProvider: { 101 }
        )

        try cache.writeRows([
            TabSwitchRow(compositeId: "1:1", windowId: 1, tabId: 1, display: "old", url: "https://old")
        ])

        let service = SwitchSourceService(
            streamedTabs: [
                TabRecord(windowId: 4, windowName: "W", tabId: 1, title: "A", url: "https://example.com/a"),
                TabRecord(windowId: 4, windowName: "W", tabId: 2, title: "B", url: "https://example.com/a#fragment"),
                TabRecord(windowId: 4, windowName: "W", tabId: 3, title: "C", url: "https://example.com/a?x=1"),
            ]
        )

        var emitted: [String] = []
        let scenario = TabSwitchScenario(service: service, cache: cache) { line in
            emitted.append(line)
        }

        try scenario.emitRows(mode: .duplicates, live: true)

        XCTAssertEqual(emitted.compactMap { TabSwitchRow.parse(tsvLine: $0)?.compositeId }, ["4:1", "4:2"])
        XCTAssertEqual(try cache.readRows().map(\ .compositeId), ["4:1", "4:2", "4:3"])
    }

    func testDuplicateSourceKeepsHashRoutedPagesDistinct() throws {
        let temp = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: temp) }

        let cache = TabSwitchCache(
            bundleId: "com.brave.Browser",
            environment: ["XDG_CACHE_HOME": temp.path],
            browserPidProvider: { 101 }
        )

        let service = SwitchSourceService(
            streamedTabs: [
                TabRecord(windowId: 5, windowName: "W", tabId: 1, title: "Route A", url: "https://app.example/web/#/configuration"),
                TabRecord(windowId: 5, windowName: "W", tabId: 2, title: "Route B", url: "https://app.example/web/#/dashboard"),
                TabRecord(windowId: 5, windowName: "W", tabId: 3, title: "Hashbang A", url: "https://legacy.example/#!/home"),
                TabRecord(windowId: 5, windowName: "W", tabId: 4, title: "Hashbang B", url: "https://legacy.example/#!/settings"),
                TabRecord(windowId: 5, windowName: "W", tabId: 5, title: "Anchor A", url: "https://docs.example/page#one"),
                TabRecord(windowId: 5, windowName: "W", tabId: 6, title: "Anchor B", url: "https://docs.example/page#two"),
                TabRecord(windowId: 5, windowName: "W", tabId: 7, title: "Bang Anchor A", url: "https://docs.example/other#!one"),
                TabRecord(windowId: 5, windowName: "W", tabId: 8, title: "Bang Anchor B", url: "https://docs.example/other#!two"),
            ]
        )

        var emitted: [String] = []
        let scenario = TabSwitchScenario(service: service, cache: cache) { line in
            emitted.append(line)
        }

        try scenario.emitRows(mode: .duplicates, live: true)

        XCTAssertEqual(
            emitted.compactMap { TabSwitchRow.parse(tsvLine: $0)?.compositeId },
            ["5:5", "5:6", "5:7", "5:8"]
        )
    }

    func testCacheWriteReplacesPreviousRows() throws {
        let temp = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: temp) }

        let cache = TabSwitchCache(
            bundleId: "com.brave.Browser",
            environment: ["XDG_CACHE_HOME": temp.path],
            browserPidProvider: { 101 }
        )

        try cache.writeRows([
            TabSwitchRow(compositeId: "1:1", windowId: 1, tabId: 1, display: "old", url: "https://old")
        ])

        try cache.writeRows([
            TabSwitchRow(compositeId: "2:2", windowId: 2, tabId: 2, display: "new", url: "https://new")
        ])

        let finalRows = try cache.readRows()
        XCTAssertEqual(finalRows.map(\ .compositeId), ["2:2"])
    }

    func testInterruptedDuplicateScanDoesNotWritePartialCache() throws {
        var tempDirs: [URL] = []
        defer {
            for dir in tempDirs {
                try? FileManager.default.removeItem(at: dir)
            }
        }

        for live in [false, true] {
            let temp = try makeTempDirectory()
            tempDirs.append(temp)
            let cache = TabSwitchCache(
                bundleId: "com.brave.Browser",
                environment: ["XDG_CACHE_HOME": temp.path],
                browserPidProvider: { 101 }
            )
            let service = SwitchSourceService(
                streamedTabs: [
                    TabRecord(windowId: 1, windowName: "W", tabId: 1, title: "A", url: "https://example.com/a"),
                    TabRecord(windowId: 1, windowName: "W", tabId: 2, title: "B", url: "https://example.com/a"),
                ],
                failureAfterTabs: 1
            )
            let scenario = TabSwitchScenario(service: service, cache: cache) { _ in }

            XCTAssertThrowsError(try scenario.emitRows(mode: .duplicates, live: live))
            XCTAssertFalse(FileManager.default.fileExists(atPath: cache.fileURL.path))
            XCTAssertTrue(try cache.readRows().isEmpty)
        }
    }

    func testEmitRowsContinuesWhenFinalCacheWriteFails() throws {
        let temp = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: temp) }

        let invalidCacheRoot = temp.appendingPathComponent("xdg-as-file")
        FileManager.default.createFile(atPath: invalidCacheRoot.path, contents: Data())

        let cache = TabSwitchCache(
            bundleId: "com.brave.Browser",
            environment: ["XDG_CACHE_HOME": invalidCacheRoot.path],
            browserPidProvider: { 101 }
        )

        let service = SwitchSourceService(
            streamedTabs: [
                TabRecord(windowId: 4, windowName: "W", tabId: 9, title: "Title", url: "https://example.com")
            ]
        )

        var emitted: [String] = []
        let scenario = TabSwitchScenario(service: service, cache: cache) { line in
            emitted.append(line)
        }

        XCTAssertNoThrow(try scenario.emitRows(mode: .all, live: true))
        XCTAssertEqual(emitted.count, 1)
        XCTAssertEqual(TabSwitchRow.parse(tsvLine: emitted[0])?.compositeId, "4:9")
    }

    func testHeaderShowsModeAndCacheAge() throws {
        let temp = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: temp) }

        let writtenAt = Date(timeIntervalSince1970: 1_000)
        let cache = TabSwitchCache(
            bundleId: "com.brave.Browser",
            environment: ["XDG_CACHE_HOME": temp.path],
            browserPidProvider: { 101 },
            now: { writtenAt }
        )

        XCTAssertEqual(
            TabSwitchScenario.header(mode: .all, cache: cache),
            "\(TabSwitchScenario.controls) | mode: all | cache: never"
        )

        try cache.writeRows([
            TabSwitchRow(compositeId: "1:1", windowId: 1, tabId: 1, display: "Tab", url: "https://example.com")
        ])

        let reader = TabSwitchCache(
            bundleId: "com.brave.Browser",
            environment: ["XDG_CACHE_HOME": temp.path],
            browserPidProvider: { 101 },
            now: { writtenAt.addingTimeInterval(42) }
        )
        XCTAssertEqual(
            TabSwitchScenario.header(mode: .duplicates, cache: reader),
            "\(TabSwitchScenario.controls) | mode: duplicates | cache: 42s ago"
        )
    }

    func testModePrompts() {
        XCTAssertEqual(TabSwitchMode.all.prompt, "tabs> ")
        XCTAssertEqual(TabSwitchMode.duplicates.prompt, "duplicates> ")
    }

    private func makeTempDirectory() throws -> URL {
        let temp = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("chrome-cli-tests-\(UUID().uuidString)", isDirectory: true)

        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        return temp
    }
}

private final class SwitchSourceService: TabServicing {
    let streamedTabs: [TabRecord]
    private let failureAfterTabs: Int?
    private(set) var streamCalls = 0

    init(streamedTabs: [TabRecord], failureAfterTabs: Int? = nil) {
        self.streamedTabs = streamedTabs
        self.failureAfterTabs = failureAfterTabs
    }

    var browserMetadata: BrowserMetadata {
        BrowserMetadata(bundleId: "com.brave.Browser")
    }

    func listTabs() throws -> ListTabsResponse {
        ListTabsResponse(browser: browserMetadata, tabs: streamedTabs)
    }

    func streamTabs(_ emit: (TabRecord) throws -> Void) throws {
        streamCalls += 1
        for (index, tab) in streamedTabs.enumerated() {
            if let failureAfterTabs, index >= failureAfterTabs {
                throw CLIError.scriptFailure("Simulated scan failure.")
            }
            try emit(tab)
        }
    }

    func activateTab(windowId: Int, tabId: Int) throws -> ActivateTabResponse {
        ActivateTabResponse(
            browser: browserMetadata,
            tab: TabIdentifier(windowId: windowId, tabId: tabId),
            focused: true
        )
    }

    func closeTab(windowId: Int, tabId: Int) throws -> CloseTabResponse {
        CloseTabResponse(
            browser: browserMetadata,
            tab: TabIdentifier(windowId: windowId, tabId: tabId),
            closed: true
        )
    }
}
