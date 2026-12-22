import ArgumentParser
import Darwin
import Foundation

@main
struct ChromeCLI: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "chrome-cli",
        abstract: "Control Chromium browsers from the command line.",
        subcommands: [
            TabsCommand.self,
            VersionCommand.self,
            HelpCommand.self
        ]
    )

    @Option(name: .long, help: "Browser selection strategy: auto, brave, chrome.")
    var browser: BrowserSelection = .auto

    @Option(name: .long, help: "Override browser bundle id (takes precedence over --browser).")
    var bundleId: String?

    var browserOptions: BrowserOptions {
        BrowserOptions(browser: browser, bundleId: bundleId)
    }

    func run() throws {
        throw CleanExit.helpRequest(Self.self)
    }

    static func main() {
        do {
            try execute(runtime: CommandRuntime.live())
        } catch let cleanExit as CleanExit {
            ChromeCLI.exit(withError: cleanExit)
        } catch {
            if shouldRenderUsage(error) {
                ChromeCLI.exit(withError: CleanExit.helpRequest(ChromeCLI.self))
            }

            let cliError = CLIError.from(error)
            JSONOutput.printError(cliError)
            Foundation.exit(cliError.exitCode)
        }
    }

    static func execute(arguments: [String]? = nil, runtime: CommandRuntime) throws {
        let command = try parseAsRoot(arguments)
        try execute(command, runtime: runtime)
    }

    private static func execute(_ command: ParsableCommand, runtime: CommandRuntime) throws {
        if let runtimeCommand = command as? any RuntimeCommand {
            try runtimeCommand.run(runtime: runtime)
        } else {
            var command = command
            try command.run()
        }
    }

    private static func shouldRenderUsage(_ error: Error) -> Bool {
        if error is ValidationError {
            return true
        }

        let errorType = String(reflecting: type(of: error))
        return errorType.contains("ArgumentParser")
    }
}

struct TabsCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "tabs",
        abstract: "Tab operations.",
        subcommands: [
            TabsListCommand.self,
            TabsActivateCommand.self,
            TabsCloseCommand.self,
            TabsSwitchCommand.self,
            TabsSwitchSourceCommand.self,
            TabsSwitchSourceLiveCommand.self,
            TabsSwitchDuplicateSourceCommand.self,
            TabsSwitchDuplicateSourceLiveCommand.self,
            TabsSwitchHeaderCommand.self,
            TabsSwitchRefreshCommand.self
        ]
    )

    func run() throws {
        throw CleanExit.helpRequest(Self.self)
    }
}

struct TabsListCommand: ParsableCommand, RuntimeCommand {
    static let configuration = CommandConfiguration(
        commandName: "list",
        abstract: "List tabs across all windows."
    )

    @ParentCommand var root: ChromeCLI

    func run(runtime: CommandRuntime) throws {
        let service = try runtime.makeTabService(root.browserOptions)

        switch runtime.outputFormat {
        case .json:
            try JSONOutput.printListTabsStreaming(browser: service.browserMetadata) { emit in
                try service.streamTabs(emit)
            }
        case .text:
            try TextOutput.printListTabsStreaming(browser: service.browserMetadata) { emit in
                try service.streamTabs(emit)
            }
        }
    }
}

struct TabsActivateCommand: ParsableCommand, RuntimeCommand {
    static let configuration = CommandConfiguration(
        commandName: "activate",
        abstract: "Activate and focus a tab by composite id."
    )

    @ParentCommand var root: ChromeCLI

    @Option(name: .long, help: "Window identifier.")
    var windowId: Int

    @Option(name: .long, help: "Tab identifier.")
    var tabId: Int

    func run(runtime: CommandRuntime) throws {
        let service = try runtime.makeTabService(root.browserOptions)
        let response = try service.activateTab(windowId: windowId, tabId: tabId)

        switch runtime.outputFormat {
        case .json:
            try JSONOutput.printSuccess(response)
        case .text:
            TextOutput.printActivateTab(response)
        }
    }
}

struct TabsCloseCommand: ParsableCommand, RuntimeCommand {
    static let configuration = CommandConfiguration(
        commandName: "close",
        abstract: "Close a tab by composite id."
    )

    @ParentCommand var root: ChromeCLI

    @Option(name: .long, help: "Window identifier.")
    var windowId: Int

    @Option(name: .long, help: "Tab identifier.")
    var tabId: Int

    func run(runtime: CommandRuntime) throws {
        let service = try runtime.makeTabService(root.browserOptions)
        let response = try service.closeTab(windowId: windowId, tabId: tabId)

        switch runtime.outputFormat {
        case .json:
            try JSONOutput.printSuccess(response)
        case .text:
            TextOutput.printCloseTab(response)
        }
    }
}

struct TabsSwitchCommand: ParsableCommand, RuntimeCommand {
    static let configuration = CommandConfiguration(
        commandName: "switch",
        abstract: "Interactively fuzzy-search tabs and activate them."
    )

    @ParentCommand var root: ChromeCLI

    func run(runtime: CommandRuntime) throws {
        guard runtime.isInteractiveTerminal() else {
            DebugLog.write("tabs switch command: non-interactive terminal detected")
            throw CLIError.scriptFailure("tabs switch requires an interactive terminal.")
        }

        let service = try runtime.makeTabService(root.browserOptions)
        DebugLog.write("tabs switch command: resolved bundleId=\(service.browserMetadata.bundleId)")
        try runtime.runTabsSwitch(service)
    }
}

struct TabsSwitchSourceCommand: ParsableCommand, RuntimeCommand {
    static let configuration = CommandConfiguration(
        commandName: "_switch-source",
        abstract: "Internal helper command for tabs switch.",
        shouldDisplay: false
    )

    @Option(
        name: .customLong("resolved-bundle-id"),
        help: ArgumentHelp("Resolved browser bundle id.", visibility: .private)
    )
    var resolvedBundleId: String

    func run(runtime: CommandRuntime) throws {
        DebugLog.write("tabs switch source command: begin resolvedBundleId=\(resolvedBundleId)")
        try makeTabSwitchScenario(resolvedBundleId: resolvedBundleId, runtime: runtime).emitRows(mode: .all, live: false)
        DebugLog.write("tabs switch source command: completed")
    }
}

struct TabsSwitchRefreshCommand: ParsableCommand, RuntimeCommand {
    static let configuration = CommandConfiguration(
        commandName: "_switch-refresh",
        abstract: "Internal helper command to refresh tabs switch cache.",
        shouldDisplay: false
    )

    @Option(
        name: .customLong("resolved-bundle-id"),
        help: ArgumentHelp("Resolved browser bundle id.", visibility: .private)
    )
    var resolvedBundleId: String

    func run(runtime: CommandRuntime) throws {
        DebugLog.write("tabs switch refresh command: begin resolvedBundleId=\(resolvedBundleId)")
        try makeTabSwitchScenario(resolvedBundleId: resolvedBundleId, runtime: runtime).refreshCache()
        DebugLog.write("tabs switch refresh command: completed")
    }
}

struct TabsSwitchSourceLiveCommand: ParsableCommand, RuntimeCommand {
    static let configuration = CommandConfiguration(
        commandName: "_switch-source-live",
        abstract: "Internal helper command for live tabs switch source.",
        shouldDisplay: false
    )

    @Option(
        name: .customLong("resolved-bundle-id"),
        help: ArgumentHelp("Resolved browser bundle id.", visibility: .private)
    )
    var resolvedBundleId: String

    func run(runtime: CommandRuntime) throws {
        DebugLog.write("tabs switch source live command: begin resolvedBundleId=\(resolvedBundleId)")
        try makeTabSwitchScenario(resolvedBundleId: resolvedBundleId, runtime: runtime).emitRows(mode: .all, live: true)
        DebugLog.write("tabs switch source live command: completed")
    }
}

struct TabsSwitchDuplicateSourceCommand: ParsableCommand, RuntimeCommand {
    static let configuration = CommandConfiguration(
        commandName: "_switch-source-duplicates",
        abstract: "Internal helper command for duplicate tabs switch source.",
        shouldDisplay: false
    )

    @Option(
        name: .customLong("resolved-bundle-id"),
        help: ArgumentHelp("Resolved browser bundle id.", visibility: .private)
    )
    var resolvedBundleId: String

    func run(runtime: CommandRuntime) throws {
        DebugLog.write("tabs switch duplicate source command: begin resolvedBundleId=\(resolvedBundleId)")
        try makeTabSwitchScenario(resolvedBundleId: resolvedBundleId, runtime: runtime).emitRows(mode: .duplicates, live: false)
        DebugLog.write("tabs switch duplicate source command: completed")
    }
}

struct TabsSwitchDuplicateSourceLiveCommand: ParsableCommand, RuntimeCommand {
    static let configuration = CommandConfiguration(
        commandName: "_switch-source-duplicates-live",
        abstract: "Internal helper command for live duplicate tabs switch source.",
        shouldDisplay: false
    )

    @Option(
        name: .customLong("resolved-bundle-id"),
        help: ArgumentHelp("Resolved browser bundle id.", visibility: .private)
    )
    var resolvedBundleId: String

    func run(runtime: CommandRuntime) throws {
        DebugLog.write("tabs switch duplicate source live command: begin resolvedBundleId=\(resolvedBundleId)")
        try makeTabSwitchScenario(resolvedBundleId: resolvedBundleId, runtime: runtime).emitRows(mode: .duplicates, live: true)
        DebugLog.write("tabs switch duplicate source live command: completed")
    }
}

struct TabsSwitchHeaderCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "_switch-header",
        abstract: "Internal helper command for tabs switch header.",
        shouldDisplay: false
    )

    @Option(
        name: .customLong("resolved-bundle-id"),
        help: ArgumentHelp("Resolved browser bundle id.", visibility: .private)
    )
    var resolvedBundleId: String

    @Option(
        name: .customLong("mode"),
        help: ArgumentHelp("Tab switch display mode.", visibility: .private)
    )
    var mode: String = "all"

    func run() throws {
        let cache = TabSwitchCache(bundleId: resolvedBundleId)
        let text = TabSwitchScenario.header(mode: TabSwitchMode(rawValue: mode) ?? .all, cache: cache)
        TabSwitchScenario.writeLine(text)
    }
}

private func makeTabSwitchScenario(resolvedBundleId: String, runtime: CommandRuntime) throws -> TabSwitchScenario {
    let service = try runtime.makeTabService(BrowserOptions(browser: .auto, bundleId: resolvedBundleId))
    let cache = TabSwitchCache(bundleId: service.browserMetadata.bundleId)
    return TabSwitchScenario(service: service, cache: cache)
}

struct VersionCommand: ParsableCommand, RuntimeCommand {
    static let configuration = CommandConfiguration(
        commandName: "version",
        abstract: "Print the chrome-cli version."
    )

    func run(runtime: CommandRuntime) throws {
        let response = VersionResponse(version: BuildInfo.version)
        switch runtime.outputFormat {
        case .json:
            try JSONOutput.printSuccess(response)
        case .text:
            TextOutput.printVersion(response)
        }
    }
}

struct HelpCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "help",
        abstract: "Show all available commands."
    )

    func run() throws {
        throw CleanExit.helpRequest(ChromeCLI.self)
    }
}
