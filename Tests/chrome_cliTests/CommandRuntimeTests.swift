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
            applicationLocator: FakeRuntimeLocator(installed: ["com.google.Chrome", "org.chromium.Chromium"]),
            binaryCommand: "chrome-cli"
        )

        let autoService = try runtime.makeTabService(BrowserOptions(browser: .auto, bundleId: nil))
        XCTAssertEqual(autoService.browserMetadata.bundleId, "com.google.Chrome")

        let overrideService = try runtime.makeTabService(
            BrowserOptions(browser: .auto, bundleId: "org.chromium.Chromium")
        )
        XCTAssertEqual(overrideService.browserMetadata.bundleId, "org.chromium.Chromium")
    }

    func testLiveRejectsUninstalledBundleId() {
        let runtime = CommandRuntime.live(
            environment: [:],
            applicationLocator: FakeRuntimeLocator(installed: []),
            binaryCommand: "chrome-cli"
        )

        XCTAssertThrowsError(
            try runtime.makeTabService(BrowserOptions(browser: .auto, bundleId: "com.example.DoesNotExist"))
        ) { error in
            guard case .browserUnavailable = error as? CLIError else {
                XCTFail("Expected browserUnavailable")
                return
            }
        }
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
