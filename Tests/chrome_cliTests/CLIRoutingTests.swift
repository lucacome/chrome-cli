import ArgumentParser
import XCTest
@testable import chrome_cli

final class CLIRoutingTests: XCTestCase {
    func testTabsListRoutesToListOperationAndResolvesBrowserOption() throws {
        let service = RecordingTabService()
        var capturedOptions: BrowserOptions?
        let runtime = makeRuntime(
            service: service,
            captureOptions: { options in
                capturedOptions = options
            }
        )

        try ChromeCLI.execute(arguments: ["--browser", "chrome", "tabs", "list"], runtime: runtime)

        XCTAssertEqual(capturedOptions?.browser, .chrome)
        XCTAssertFalse(service.didListTabs)
        XCTAssertTrue(service.streamedTabs)
    }

    func testTabsActivateRoutesToActivateOperation() throws {
        let service = RecordingTabService()
        let runtime = makeRuntime(service: service)

        try ChromeCLI.execute(arguments: [
            "--bundle-id", "org.chromium.Chromium",
            "tabs", "activate",
            "--window-id", "500",
            "--tab-id", "700"
        ], runtime: runtime)

        XCTAssertEqual(service.activated, TabIdentifier(windowId: 500, tabId: 700))
    }

    func testTabsCloseRoutesToCloseOperation() throws {
        let service = RecordingTabService()
        let runtime = makeRuntime(service: service)

        try ChromeCLI.execute(arguments: [
            "tabs", "close",
            "--window-id", "12",
            "--tab-id", "13"
        ], runtime: runtime)

        XCTAssertEqual(service.closed, TabIdentifier(windowId: 12, tabId: 13))
    }

    func testInvalidArgumentsThrowParserError() {
        XCTAssertThrowsError(try ChromeCLI.parseAsRoot(["tabs", "activate", "--window-id", "1"]))
    }

    func testMissingRootSubcommandReturnsHelpRequest() throws {
        let runtime = makeRuntime(service: RecordingTabService())
        XCTAssertThrowsError(try ChromeCLI.execute(arguments: [], runtime: runtime)) { error in
            XCTAssertTrue(error is CleanExit)
        }
    }

    func testMissingTabsSubcommandReturnsHelpRequest() throws {
        let runtime = makeRuntime(service: RecordingTabService())
        XCTAssertThrowsError(try ChromeCLI.execute(arguments: ["tabs"], runtime: runtime)) { error in
            XCTAssertTrue(error is CleanExit)
        }
    }

    func testVersionCommandRoutesAtRoot() throws {
        let runtime = makeRuntime(service: RecordingTabService())
        try ChromeCLI.execute(arguments: ["version"], runtime: runtime)
    }

    func testTabsSwitchRoutesToSwitchRunner() throws {
        let service = RecordingTabService()
        var capturedOptions: BrowserOptions?
        var switchInvoked = false
        let runtime = makeRuntime(
            service: service,
            captureOptions: { capturedOptions = $0 },
            runTabsSwitch: { incomingService in
                switchInvoked = true
                XCTAssertEqual(incomingService.browserMetadata.bundleId, "com.brave.Browser")
            },
            isInteractiveTerminal: { true }
        )

        try ChromeCLI.execute(arguments: ["--browser", "brave", "tabs", "switch"], runtime: runtime)

        XCTAssertEqual(capturedOptions?.browser, .brave)
        XCTAssertTrue(switchInvoked)
    }

    func testTabsSwitchRejectsNonInteractiveTerminal() throws {
        let runtime = makeRuntime(
            service: RecordingTabService(),
            isInteractiveTerminal: { false }
        )

        XCTAssertThrowsError(try ChromeCLI.execute(arguments: ["tabs", "switch"], runtime: runtime)) { error in
            XCTAssertEqual(
                error as? CLIError,
                .scriptFailure("tabs switch requires an interactive terminal.")
            )
        }
    }

    func testHelpCommandReturnsCleanExitHelpRequest() throws {
        let runtime = makeRuntime(service: RecordingTabService())
        XCTAssertThrowsError(try ChromeCLI.execute(arguments: ["help"], runtime: runtime)) { error in
            XCTAssertTrue(error is CleanExit)
        }
    }

    func testTabsHelpFlagParsesSuccessfully() {
        XCTAssertNoThrow(try ChromeCLI.parseAsRoot(["tabs", "--help"]))
    }

    func testNestedCommandHelpFlagParsesSuccessfully() {
        XCTAssertNoThrow(try ChromeCLI.parseAsRoot(["tabs", "list", "--help"]))
    }

    private func makeRuntime(
        service: TabServicing,
        captureOptions: @escaping (BrowserOptions) -> Void = { _ in },
        runTabsSwitch: @escaping (TabServicing) throws -> Void = { _ in },
        isInteractiveTerminal: @escaping () -> Bool = { true },
        outputFormat: OutputFormat = .text
    ) -> CommandRuntime {
        CommandRuntime(
            makeTabService: { options in
                captureOptions(options)
                return service
            },
            makeResolvedTabService: { _ in service },
            runTabsSwitch: runTabsSwitch,
            isInteractiveTerminal: isInteractiveTerminal,
            outputFormat: outputFormat
        )
    }
}

private final class RecordingTabService: TabServicing {
    private(set) var didListTabs = false
    private(set) var activated: TabIdentifier?
    private(set) var closed: TabIdentifier?
    private(set) var streamedTabs = false

    var browserMetadata: BrowserMetadata {
        BrowserMetadata(bundleId: "com.brave.Browser")
    }

    func listTabs() throws -> ListTabsResponse {
        didListTabs = true
        return ListTabsResponse(browser: browserMetadata, tabs: [])
    }

    func streamTabs(_ emit: (TabRecord) throws -> Void) throws {
        streamedTabs = true
    }

    func activateTab(windowId: Int, tabId: Int) throws -> ActivateTabResponse {
        let id = TabIdentifier(windowId: windowId, tabId: tabId)
        activated = id
        return ActivateTabResponse(browser: browserMetadata, tab: id, focused: true)
    }

    func closeTab(windowId: Int, tabId: Int) throws -> CloseTabResponse {
        let id = TabIdentifier(windowId: windowId, tabId: tabId)
        closed = id
        return CloseTabResponse(browser: browserMetadata, tab: id, closed: true)
    }
}
