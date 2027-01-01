import Darwin
import Dispatch
import Foundation

private final class FZFChildSignalRelay: @unchecked Sendable {
    private let lock = NSLock()
    private var pid: pid_t = 0
    private var pendingSignals: [Int32] = []
    private var sigtermForwarded = false
    private var detached = false

    func forward(_ signal: Int32) {
        lock.lock()
        defer { lock.unlock() }
        guard !detached else { return }
        if pid > 0 {
            if kill(pid, signal) == 0, signal == SIGTERM {
                sigtermForwarded = true
            }
        } else {
            pendingSignals.append(signal)
        }
    }

    func attach(pid: pid_t) {
        lock.lock()
        defer { lock.unlock() }
        self.pid = pid
        for signal in pendingSignals {
            if kill(pid, signal) == 0, signal == SIGTERM {
                sigtermForwarded = true
            }
        }
        pendingSignals.removeAll()
    }

    func detach() {
        lock.lock()
        detached = true
        pid = 0
        pendingSignals.removeAll()
        lock.unlock()
    }

    var didForwardSIGTERM: Bool {
        lock.lock()
        defer { lock.unlock() }
        return sigtermForwarded
    }
}

struct TabSwitchFZFRunner {
    let fzfPath: String
    let pbcopyPath: String

    func run(binaryCommand: String, bundleId: String) throws {
        let executableCommand = resolvedBinaryCommand(binaryCommand)
        DebugLog.write("tabs switch runner: start bundleId=\(bundleId) binary=\(binaryCommand) resolvedBinary=\(executableCommand)")

        let args = arguments(binaryCommand: executableCommand, bundleId: bundleId)
        DebugLog.write("tabs switch runner: fzfPath=\(fzfPath)")
        DebugLog.write("tabs switch runner: fzfArgs=\(args)")
        DebugLog.write("tabs switch runner: launching via posix_spawn")

        let result = try runFZF(arguments: args)
        let exitCode = Self.exitCode(
            fromWaitStatus: result.status,
            forwardedSIGTERM: result.forwardedSIGTERM
        )
        DebugLog.write("tabs switch runner: fzf exited waitStatus=\(result.status) exitCode=\(exitCode)")
        if exitCode != 0 {
            Foundation.exit(exitCode)
        }
    }

    // Treat fzf's abort (Ctrl-C/Esc, 130) as a normal quit unless SIGTERM caused it.
    static func exitCode(fromWaitStatus status: Int32, forwardedSIGTERM: Bool = false) -> Int32 {
        let signal = status & 0x7f
        let code: Int32
        if signal == 0 {
            code = (status >> 8) & 0xff
        } else if signal == 0x7f {
            code = 1
        } else {
            code = 128 + signal
        }
        return code == 130 && !forwardedSIGTERM ? 0 : code
    }

    private func runFZF(arguments: [String]) throws -> (status: Int32, forwardedSIGTERM: Bool) {
        var blockedSignals = sigset_t()
        sigemptyset(&blockedSignals)
        sigaddset(&blockedSignals, SIGINT)
        sigaddset(&blockedSignals, SIGTERM)
        var previousMask = sigset_t()
        let blockError = pthread_sigmask(SIG_BLOCK, &blockedSignals, &previousMask)
        if blockError != 0 {
            let message = String(cString: strerror(blockError))
            DebugLog.write("tabs switch runner: pthread_sigmask block failed errno=\(blockError) message=\(message)")
            throw CLIError.scriptFailure("Failed to block signals: \(message)")
        }
        defer { pthread_sigmask(SIG_SETMASK, &previousMask, nil) }

        var argv: [UnsafeMutablePointer<CChar>?] = []
        argv.reserveCapacity(arguments.count + 2)
        argv.append(strdup(fzfPath))
        for arg in arguments {
            argv.append(strdup(arg))
        }
        argv.append(nil)

        defer {
            for pointer in argv where pointer != nil {
                free(pointer)
            }
        }

        var attributes: posix_spawnattr_t?
        let initError = posix_spawnattr_init(&attributes)
        if initError != 0 {
            let message = String(cString: strerror(initError))
            DebugLog.write("tabs switch runner: posix_spawnattr_init failed errno=\(initError) message=\(message)")
            throw CLIError.scriptFailure("Failed to prepare fzf launch: \(message)")
        }
        defer { posix_spawnattr_destroy(&attributes) }
        var defaultSignals = sigset_t()
        sigemptyset(&defaultSignals)
        sigaddset(&defaultSignals, SIGINT)
        sigaddset(&defaultSignals, SIGTERM)
        let sigdefaultError = posix_spawnattr_setsigdefault(&attributes, &defaultSignals)
        if sigdefaultError != 0 {
            let message = String(cString: strerror(sigdefaultError))
            DebugLog.write("tabs switch runner: posix_spawnattr_setsigdefault failed errno=\(sigdefaultError) message=\(message)")
            throw CLIError.scriptFailure("Failed to prepare fzf launch: \(message)")
        }
        let flagsError = posix_spawnattr_setflags(
            &attributes,
            Int16(POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK)
        )
        if flagsError != 0 {
            let message = String(cString: strerror(flagsError))
            DebugLog.write("tabs switch runner: posix_spawnattr_setflags failed errno=\(flagsError) message=\(message)")
            throw CLIError.scriptFailure("Failed to prepare fzf launch: \(message)")
        }
        var childSignals = sigset_t()
        sigemptyset(&childSignals)
        let sigmaskError = posix_spawnattr_setsigmask(&attributes, &childSignals)
        if sigmaskError != 0 {
            let message = String(cString: strerror(sigmaskError))
            DebugLog.write("tabs switch runner: posix_spawnattr_setsigmask failed errno=\(sigmaskError) message=\(message)")
            throw CLIError.scriptFailure("Failed to prepare fzf launch: \(message)")
        }

        let previousSIGINT = signal(SIGINT, SIG_IGN)
        defer { signal(SIGINT, previousSIGINT) }
        let previousSIGTERM = signal(SIGTERM, SIG_IGN)
        defer { signal(SIGTERM, previousSIGTERM) }

        let signalRelay = FZFChildSignalRelay()
        let signalQueue = DispatchQueue(label: "chrome-cli.fzf-signals")
        let sigintSource = DispatchSource.makeSignalSource(signal: SIGINT, queue: signalQueue)
        sigintSource.setEventHandler { signalRelay.forward(SIGINT) }
        let sigtermSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: signalQueue)
        sigtermSource.setEventHandler { signalRelay.forward(SIGTERM) }

        sigintSource.resume()
        sigtermSource.resume()
        defer {
            sigintSource.cancel()
            sigtermSource.cancel()
        }

        var pid: pid_t = 0
        let spawnError = posix_spawn(&pid, fzfPath, nil, &attributes, argv, environ)
        if spawnError != 0 {
            let message = String(cString: strerror(spawnError))
            DebugLog.write("tabs switch runner: posix_spawn failed errno=\(spawnError) message=\(message)")
            throw CLIError.scriptFailure("Failed to launch fzf: \(message)")
        }

        signalRelay.attach(pid: pid)
        defer { signalRelay.detach() }

        let unblockError = pthread_sigmask(SIG_SETMASK, &previousMask, nil)
        if unblockError != 0 {
            let message = String(cString: strerror(unblockError))
            DebugLog.write("tabs switch runner: pthread_sigmask unblock failed errno=\(unblockError) message=\(message)")
            throw CLIError.scriptFailure("Failed to unblock signals: \(message)")
        }

        var info = siginfo_t()
        var waitedInfo: Int32
        repeat {
            waitedInfo = waitid(P_PID, id_t(pid), &info, WEXITED | WNOWAIT)
        } while waitedInfo == -1 && errno == EINTR

        if waitedInfo == -1 {
            let waitError = errno
            let message = String(cString: strerror(waitError))
            DebugLog.write("tabs switch runner: waitid failed errno=\(waitError) message=\(message)")
            throw CLIError.scriptFailure("Failed to wait for fzf: \(message)")
        }

        signalRelay.detach()
        let forwardedSIGTERM = signalRelay.didForwardSIGTERM

        var status: Int32 = 0
        var waited: pid_t
        repeat {
            waited = waitpid(pid, &status, 0)
        } while waited == -1 && errno == EINTR

        if waited == -1 {
            let waitError = errno
            let message = String(cString: strerror(waitError))
            DebugLog.write("tabs switch runner: waitpid failed errno=\(waitError) message=\(message)")
            throw CLIError.scriptFailure("Failed to reap fzf: \(message)")
        }
        return (status, forwardedSIGTERM)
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
