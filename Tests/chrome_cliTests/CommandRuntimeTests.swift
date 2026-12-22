import XCTest
@testable import chrome_cli

final class CommandRuntimeTests: XCTestCase {
    func testLiveUsesEnvironmentOutputFormat() {
        let jsonRuntime = CommandRuntime.live(
            environment: ["OUTPUT_FORMAT": "json"],
            binaryCommand: "chrome-cli"
        )
        XCTAssertEqual(jsonRuntime.outputFormat, .json)

        let textRuntime = CommandRuntime.live(
            environment: ["OUTPUT_FORMAT": "invalid"],
            binaryCommand: "chrome-cli"
        )
        XCTAssertEqual(textRuntime.outputFormat, .text)
    }

    func testLiveResolvesBrowserOptions() throws {
        let runtime = CommandRuntime.live(
            environment: [:],
            applicationLocator: FakeRuntimeLocator(installed: ["org.chromium.Chromium"]),
            binaryCommand: "chrome-cli"
        )

        let service = try runtime.makeTabService(BrowserOptions(browser: .auto, bundleId: nil))
        XCTAssertEqual(service.browserMetadata.bundleId, "org.chromium.Chromium")
    }

    func testLiveResolvedBundleServiceDoesNotRecheckInstallation() throws {
        let runtime = CommandRuntime.live(
            environment: [:],
            applicationLocator: FakeRuntimeLocator(installed: []),
            binaryCommand: "chrome-cli"
        )

        XCTAssertThrowsError(try runtime.makeTabService(BrowserOptions(browser: .auto, bundleId: nil)))
        let service = runtime.makeResolvedTabService("com.example.Resolved")
        XCTAssertEqual(service.browserMetadata.bundleId, "com.example.Resolved")
    }

    func testLiveUsesInjectedInteractiveTerminalCheck() {
        let nonInteractive = CommandRuntime.live(
            environment: [:],
            binaryCommand: "chrome-cli",
            isInteractiveTerminal: { false }
        )
        XCTAssertFalse(nonInteractive.isInteractiveTerminal())

        let interactive = CommandRuntime.live(
            environment: [:],
            binaryCommand: "chrome-cli",
            isInteractiveTerminal: { true }
        )
        XCTAssertTrue(interactive.isInteractiveTerminal())
    }
}

private struct FakeRuntimeLocator: ApplicationLocating {
    let installed: Set<String>

    init(installed: [String]) {
        self.installed = Set(installed)
    }

    func isInstalled(bundleIdentifier: String) -> Bool {
        installed.contains(bundleIdentifier)
    }
}
