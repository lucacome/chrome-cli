@testable import chrome_cli
import XCTest

final class AppleScriptTabAutomationTests: XCTestCase {
    func testStreamTabsParsesNestedAppleScriptOutput() throws {
        var scripts: [String] = []
        let automation = AppleScriptTabAutomation(
            bundleId: "com.brave.Browser",
            execute: { source in
                scripts.append(source)
                return Self.listDescriptor([
                    ["101", "Window A", "1001", "Hello\tWorld", "https://example.com/a"],
                    ["102", "Window B", "1002", "Second\nLine", "https://example.org/b"],
                ])
            },
            isRunning: { true }
        )

        var tabs: [TabRecord] = []
        try automation.streamTabs { tabs.append($0) }

        XCTAssertEqual(scripts.count, 1)
        XCTAssertTrue(scripts[0].contains("tell application id \"com.brave.Browser\""))
        XCTAssertTrue(scripts[0].contains("properties of tabs of w"))
        XCTAssertEqual(tabs.count, 2)
        XCTAssertEqual(tabs[0].windowId, 101)
        XCTAssertEqual(tabs[0].windowName, "Window A")
        XCTAssertEqual(tabs[0].tabId, 1001)
        XCTAssertEqual(tabs[0].title, "Hello\tWorld")
        XCTAssertEqual(tabs[0].url, "https://example.com/a")
        XCTAssertEqual(tabs[1].title, "Second\nLine")
    }

    func testNotRunningThrowsBrowserUnavailableWithoutRunningScript() {
        var executeCalls = 0
        let automation = AppleScriptTabAutomation(
            bundleId: "com.brave.Browser",
            execute: { _ in
                executeCalls += 1
                return NSAppleEventDescriptor.list()
            },
            isRunning: { false }
        )

        XCTAssertThrowsError(try automation.listTabs()) { error in
            XCTAssertEqual(error as? CLIError, .browserUnavailable("Browser 'com.brave.Browser' is not running."))
        }
        XCTAssertEqual(executeCalls, 0)
    }

    func testActivateAndCloseUseBrowserCommands() throws {
        var scripts: [String] = []
        var results = [NSAppleEventDescriptor(boolean: true), NSAppleEventDescriptor(boolean: false)]
        let automation = AppleScriptTabAutomation(
            bundleId: "com.brave.Browser",
            execute: { source in
                scripts.append(source)
                return results.removeFirst()
            },
            isRunning: { true }
        )

        XCTAssertTrue(try automation.activateTab(windowId: 7, tabId: 10))
        XCTAssertFalse(try automation.closeTab(windowId: 7, tabId: 10))

        XCTAssertTrue(scripts[0].contains("windows whose id is \"7\""))
        XCTAssertTrue(scripts[0].contains("properties of tabs of w"))
        XCTAssertTrue(scripts[0].contains("set active tab index of w to tabIndex"))
        XCTAssertFalse(scripts[0].contains("set active tab of w"))
        XCTAssertTrue(scripts[0].contains("set index of w to 1"))
        XCTAssertTrue(scripts[0].contains("activate"))
        XCTAssertTrue(scripts[0].contains("frontmost"))
        XCTAssertTrue(scripts[0].contains("id of window 1 is \"7\""))
        XCTAssertTrue(scripts[0].contains("id of active tab of window 1 is \"10\""))
        XCTAssertTrue(scripts[1].contains("close (item 1 of matchingTabs)"))
    }

    func testActivateReturnsFalseWhenFocusCannotBeConfirmed() throws {
        let automation = AppleScriptTabAutomation(
            bundleId: "com.brave.Browser",
            execute: { _ in NSAppleEventDescriptor(boolean: false) },
            isRunning: { true }
        )

        XCTAssertFalse(try automation.activateTab(windowId: 7, tabId: 10))
    }

    func testBundleIdIsEscapedInAppleScriptLiteral() throws {
        var captured = ""
        let automation = AppleScriptTabAutomation(
            bundleId: "com.example.\"quoted\"",
            execute: { source in
                captured = source
                return NSAppleEventDescriptor.list()
            },
            isRunning: { true }
        )

        _ = try automation.listTabs()
        XCTAssertTrue(captured.contains("tell application id \"com.example.\\\"quoted\\\"\""))
    }

    func testMalformedAppleScriptRowsThrowScriptFailure() {
        let invalidRows = [
            [["101", "Window", "1001"]],
            [["101", "Window", "not-a-number", "Title", "https://example.com"]],
        ]

        for rows in invalidRows {
            let automation = AppleScriptTabAutomation(
                bundleId: "com.brave.Browser",
                execute: { _ in Self.listDescriptor(rows) },
                isRunning: { true }
            )

            XCTAssertThrowsError(try automation.listTabs()) { error in
                XCTAssertEqual(error as? CLIError, .scriptFailure("Unexpected AppleScript tab output."))
            }
        }
    }

    func testAppleScriptErrorsBecomeScriptFailure() {
        XCTAssertThrowsError(try AppleScriptExecutor.run("this is not valid AppleScript )")) { error in
            guard case .scriptFailure(let message) = error as? CLIError else {
                XCTFail("Expected scriptFailure, got \(error)")
                return
            }
            XCTAssertFalse(message.isEmpty)
        }
    }

    private static func listDescriptor(_ rows: [[String]]) -> NSAppleEventDescriptor {
        let outer = NSAppleEventDescriptor.list()
        for (rowIndex, row) in rows.enumerated() {
            let inner = NSAppleEventDescriptor.list()
            for (fieldIndex, value) in row.enumerated() {
                inner.insert(NSAppleEventDescriptor(string: value), at: fieldIndex + 1)
            }
            outer.insert(inner, at: rowIndex + 1)
        }
        return outer
    }
}
