import Darwin
import Foundation

struct TabSwitchFZFRunner {
    let fzfPath: String
    let pbcopyPath: String

    func run(binaryCommand: String, bundleId: String) throws {
        let executableCommand = resolvedBinaryCommand(binaryCommand)
        DebugLog.write("tabs switch runner: start bundleId=\(bundleId) binary=\(binaryCommand) resolvedBinary=\(executableCommand)")

        let args = arguments(binaryCommand: executableCommand, bundleId: bundleId)
        DebugLog.write("tabs switch runner: fzfPath=\(fzfPath)")
        DebugLog.write("tabs switch runner: fzfArgs=\(args)")
        DebugLog.write("tabs switch runner: launching via execv")

        var argv: [UnsafeMutablePointer<CChar>?] = []
        argv.reserveCapacity(args.count + 2)
        argv.append(strdup(fzfPath))
        for arg in args {
            argv.append(strdup(arg))
        }
        argv.append(nil)

        defer {
            for pointer in argv where pointer != nil {
                free(pointer)
            }
        }

        execv(fzfPath, argv)
        let launchError = errno
        let launchErrorMessage = String(cString: strerror(launchError))
        DebugLog.write("tabs switch runner: execv failed errno=\(launchError) message=\(launchErrorMessage)")
        throw CLIError.scriptFailure("Failed to launch fzf: \(launchErrorMessage)")
    }

    func arguments(binaryCommand: String, bundleId: String) -> [String] {
        let sourceCommand = self.sourceCommand(binaryCommand: binaryCommand, bundleId: bundleId)
        let liveSourceCommand = self.sourceCommand(binaryCommand: binaryCommand, bundleId: bundleId, live: true)
        let duplicateSourceCommand = self.sourceCommand(binaryCommand: binaryCommand, bundleId: bundleId, mode: .duplicates)
        let duplicateLiveSourceCommand = self.sourceCommand(binaryCommand: binaryCommand, bundleId: bundleId, mode: .duplicates, live: true)
        let allHeaderCommand = switchHeaderCommand(binaryCommand: binaryCommand, bundleId: bundleId, mode: .all)
        let duplicateHeaderCommand = switchHeaderCommand(binaryCommand: binaryCommand, bundleId: bundleId, mode: .duplicates)
        let modeHeaderCommand = modeHeaderCommand(allHeaderCommand: allHeaderCommand, duplicateHeaderCommand: duplicateHeaderCommand)
        let header = headerText(bundleId: bundleId)
        let prompt = TabSwitchMode.all.prompt
        let duplicatePrompt = TabSwitchMode.duplicates.prompt

        let activateCommand =
            "\(shellEscape(binaryCommand)) --bundle-id \(shellEscape(bundleId)) tabs activate --window-id {2} --tab-id {3} >/dev/null 2>&1"

        let closeCommand =
            "\(shellEscape(binaryCommand)) --bundle-id \(shellEscape(bundleId)) tabs close --window-id {2} --tab-id {3} >/dev/null 2>&1"

        let copyIDCommand = "printf %s {1} | \(shellEscape(pbcopyPath)) >/dev/null 2>&1"
        let copyURLCommand = "printf %s {5} | \(shellEscape(pbcopyPath)) >/dev/null 2>&1"
        let liveRefreshAction = "reload-sync(\(liveSourceCommand))+transform-header(\(allHeaderCommand))"
        let duplicateLiveRefreshAction = "reload-sync(\(duplicateLiveSourceCommand))+transform-header(\(duplicateHeaderCommand))"
        let toggleDuplicateAction = transformCommand(
            duplicateModeAction: [
                "change-prompt(\(prompt))",
                "reload-sync(\(sourceCommand))",
                "transform-header(\(allHeaderCommand))",
            ].joined(separator: "+"),
            allModeAction: [
                "change-prompt(\(duplicatePrompt))",
                "reload-sync(\(duplicateSourceCommand))",
                "transform-header(\(duplicateHeaderCommand))",
            ].joined(separator: "+")
        )
        let refreshAction = transformCommand(
            duplicateModeAction: duplicateLiveRefreshAction,
            allModeAction: liveRefreshAction
        )
        let afterCloseAction = transformCommand(
            duplicateModeAction: duplicateLiveRefreshAction,
            allModeAction: "exclude+transform-header(\(allHeaderCommand))"
        )

        return [
            "--exact",
            "--ansi",
            "--delimiter", "\t",
            "--with-nth", "4",
            "--prompt", prompt,
            "--header", header,
            "--bind", "start:reload(\(sourceCommand))",
            "--bind", "load:reload-sync(\(liveSourceCommand))+transform-header(\(allHeaderCommand))+unbind(load)",
            "--bind", "ctrl-r:transform:\(refreshAction)",
            "--bind", "enter:execute-silent(\(activateCommand))",
            "--bind", "ctrl-x:execute-silent(\(closeCommand))+transform:\(afterCloseAction)",
            "--bind", "ctrl-y:execute-silent(\(copyIDCommand))",
            "--bind", "ctrl-u:execute-silent(\(copyURLCommand))",
            "--bind", "focus:transform-header(\(modeHeaderCommand))",
            "--bind", "result:transform-header(\(modeHeaderCommand))",
            "--bind", "ctrl-d:transform:\(toggleDuplicateAction)",
            "--bind", "ctrl-c:abort",
        ]
    }

    func sourceCommand(
        binaryCommand: String,
        bundleId: String,
        mode: TabSwitchMode = .all,
        live: Bool = false
    ) -> String {
        let subcommand: String
        switch (mode, live) {
        case (.all, false):
            subcommand = "_switch-source"
        case (.all, true):
            subcommand = "_switch-source-live"
        case (.duplicates, false):
            subcommand = "_switch-source-duplicates"
        case (.duplicates, true):
            subcommand = "_switch-source-duplicates-live"
        }
        return "\(shellEscape(binaryCommand)) tabs \(subcommand) --resolved-bundle-id \(shellEscape(bundleId))"
    }

    private func headerText(bundleId: String) -> String {
        TabSwitchScenario.header(mode: .all, cache: TabSwitchCache(bundleId: bundleId))
    }

    private func switchHeaderCommand(binaryCommand: String, bundleId: String, mode: TabSwitchMode) -> String {
        "\(shellEscape(binaryCommand)) tabs _switch-header --resolved-bundle-id \(shellEscape(bundleId)) --mode \(mode.rawValue)"
    }

    private func modeHeaderCommand(allHeaderCommand: String, duplicateHeaderCommand: String) -> String {
        "[ \"$FZF_PROMPT\" = \"\(TabSwitchMode.duplicates.prompt)\" ] && \(duplicateHeaderCommand) || \(allHeaderCommand)"
    }

    private func transformCommand(
        duplicateModeAction: String,
        allModeAction: String
    ) -> String {
        let duplicateBranch = "printf %s \(shellEscape(duplicateModeAction))"
        let allBranch = "printf %s \(shellEscape(allModeAction))"
        return "[ \"$FZF_PROMPT\" = \"\(TabSwitchMode.duplicates.prompt)\" ] && \(duplicateBranch) || \(allBranch)"
    }

    private func resolvedBinaryCommand(_ binaryCommand: String) -> String {
        guard binaryCommand.contains("/") else {
            return binaryCommand
        }

        if binaryCommand.hasPrefix("/") {
            return binaryCommand
        }

        let currentDirectory = FileManager.default.currentDirectoryPath
        let absoluteURL = URL(fileURLWithPath: currentDirectory, isDirectory: true)
            .appendingPathComponent(binaryCommand)
            .standardizedFileURL
        return absoluteURL.path
    }
}
