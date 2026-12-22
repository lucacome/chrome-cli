import ArgumentParser
import Darwin
import Foundation

struct CommandRuntime {
    let makeTabService: (BrowserOptions) throws -> TabServicing
    let makeResolvedTabService: (String) -> TabServicing
    let runTabsSwitch: (TabServicing) throws -> Void
    let isInteractiveTerminal: () -> Bool
    let outputFormat: OutputFormat

    static func live(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        applicationLocator: ApplicationLocating = WorkspaceApplicationLocator(),
        binaryCommand: String = CommandLine.arguments.first ?? "chrome-cli",
        isInteractiveTerminal: @escaping () -> Bool = {
            isatty(STDIN_FILENO) == 1 && isatty(STDOUT_FILENO) == 1
        }
    ) -> CommandRuntime {
        let toolLocator = ToolLocator(environment: environment)
        return CommandRuntime(
            makeTabService: { options in
                let resolver = BrowserResolver(locator: applicationLocator)
                let browser = try resolver.resolve(options: options)
                return Self.makeResolvedTabService(browser.bundleId)
            },
            makeResolvedTabService: Self.makeResolvedTabService,
            runTabsSwitch: { service in
                DebugLog.write("tabs switch: resolving tools bundleId=\(service.browserMetadata.bundleId)")
                let fzfPath = try toolLocator.require(tool: "fzf", hint: "Install it to use tabs switch.")
                let pbcopyPath = try toolLocator.require(tool: "pbcopy", hint: "Install it to copy selected values from tabs switch.")
                DebugLog.write("tabs switch: using fzfPath=\(fzfPath) pbcopyPath=\(pbcopyPath)")

                let runner = TabSwitchFZFRunner(fzfPath: fzfPath, pbcopyPath: pbcopyPath)
                DebugLog.write("tabs switch: commandLineBinary=\(binaryCommand)")
                try runner.run(binaryCommand: binaryCommand, bundleId: service.browserMetadata.bundleId)
                DebugLog.write("tabs switch: runner completed")
            },
            isInteractiveTerminal: isInteractiveTerminal,
            outputFormat: OutputFormat.from(environment: environment)
        )
    }

    private static func makeResolvedTabService(_ bundleId: String) -> TabServicing {
        TabService(
            browser: BrowserTarget(bundleId: bundleId),
            automation: AppleScriptTabAutomation(bundleId: bundleId)
        )
    }
}

protocol RuntimeCommand: ParsableCommand {
    func run(runtime: CommandRuntime) throws
}

extension RuntimeCommand {
    mutating func run() throws {
        try run(runtime: CommandRuntime.live())
    }
}
