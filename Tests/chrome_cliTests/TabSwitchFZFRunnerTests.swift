import XCTest
@testable import chrome_cli

final class TabSwitchFZFRunnerTests: XCTestCase {
    func testArgumentsIncludeExpectedBindingsAndFieldMappings() {
        let runner = TabSwitchFZFRunner(
            fzfPath: "/usr/local/bin/fzf",
            pbcopyPath: "/usr/bin/pbcopy"
        )

        let args = runner.arguments(binaryCommand: "chrome-cli", bundleId: "com.brave.Browser")

        XCTAssertTrue(args.contains("--delimiter"))
        XCTAssertTrue(args.contains("--ansi"))
        XCTAssertFalse(args.contains("--listen"))
        XCTAssertTrue(args.contains("\t"))
        XCTAssertFalse(args.contains("--nth"))
        XCTAssertTrue(args.contains("--with-nth"))
        XCTAssertTrue(args.contains("4"))
        XCTAssertEqual(optionValue(args: args, option: "--prompt"), "tabs> ")
        XCTAssertEqual(optionValue(args: args, option: "--header")?.contains("cache:"), true)
        XCTAssertEqual(optionValue(args: args, option: "--header")?.contains("mode: all"), true)

        let binds = extractBindValues(args: args)

        XCTAssertTrue(binds.contains {
            $0.contains("start:reload(") &&
            $0.contains("tabs _switch-source --resolved-bundle-id")
        })
        XCTAssertTrue(binds.contains {
            $0.contains("load:reload-sync(") &&
            $0.contains("tabs _switch-source-live") &&
            $0.contains("+transform-header(") &&
            $0.contains("tabs _switch-header") &&
            $0.contains("+unbind(load)")
        })
        XCTAssertTrue(binds.contains {
            $0.contains("ctrl-r:transform:") &&
            $0.contains("tabs _switch-source-live") &&
            $0.contains("tabs _switch-source-duplicates-live") &&
            $0.contains("+transform-header(")
        })

        XCTAssertTrue(binds.contains {
            $0.contains("enter:execute-silent(") &&
            $0.contains("tabs activate") &&
            $0.contains("--window-id {2}") &&
            $0.contains("--tab-id {3}")
        })

        XCTAssertTrue(binds.contains {
            $0.contains("ctrl-x:execute-silent(") &&
            $0.contains("+transform:") &&
            $0.contains("tabs close") &&
            $0.contains("--window-id {2}") &&
            $0.contains("--tab-id {3}") &&
            $0.contains("exclude+transform-header(") &&
            $0.contains("tabs _switch-source-duplicates-live") &&
            $0.contains("+transform-header(") &&
            $0.contains("tabs _switch-header")
        })

        XCTAssertTrue(binds.contains {
            $0.contains("ctrl-y:execute-silent(") &&
            $0.contains("printf %s {1}") &&
            $0.contains("pbcopy")
        })

        XCTAssertTrue(binds.contains {
            $0.contains("ctrl-u:execute-silent(") &&
            $0.contains("printf %s {5}") &&
            $0.contains("pbcopy")
        })

        XCTAssertTrue(binds.contains {
            $0.contains("ctrl-d:transform:") &&
            $0.contains("tabs _switch-source-duplicates --resolved-bundle-id") &&
            $0.contains("tabs _switch-source --resolved-bundle-id") &&
            $0.contains("change-prompt(duplicates> )") &&
            $0.contains("change-prompt(tabs> )")
        })
        let toggleBind = binds.first { $0.contains("ctrl-d:transform:") } ?? ""
        XCTAssertFalse(toggleBind.contains("reload(./"))
        XCTAssertFalse(toggleBind.contains("reload(chrome-cli tabs _switch-source-live"))
        XCTAssertFalse(toggleBind.contains("reload(chrome-cli tabs _switch-source-duplicates-live"))
        XCTAssertFalse(toggleBind.contains("bg-transform"))
        XCTAssertFalse(toggleBind.contains("tabs _switch-source-live"))
        XCTAssertFalse(toggleBind.contains("tabs _switch-source-duplicates-live"))
        XCTAssertFalse(toggleBind.contains("trigger(alt-d)"))
        XCTAssertFalse(toggleBind.contains("trigger(alt-a)"))
        XCTAssertFalse(binds.contains("ctrl-d:abort"))
        XCTAssertFalse(binds.contains { $0.hasPrefix("alt-a:") })
        XCTAssertFalse(binds.contains { $0.hasPrefix("alt-d:") })
    }

    func testSourceCommandUsesHiddenSwitchSourceSubcommand() {
        let runner = TabSwitchFZFRunner(
            fzfPath: "/usr/local/bin/fzf",
            pbcopyPath: "/usr/bin/pbcopy"
        )

        let command = runner.sourceCommand(binaryCommand: "chrome-cli", bundleId: "com.brave.Browser")
        XCTAssertTrue(command.contains("tabs _switch-source --resolved-bundle-id"))
        XCTAssertTrue(command.contains("com.brave.Browser"))
    }

    func testExitCodeMappingTreatsFZFAbortAsSuccess() {
        XCTAssertEqual(TabSwitchFZFRunner.exitCode(fromWaitStatus: 0), 0)
        XCTAssertEqual(TabSwitchFZFRunner.exitCode(fromWaitStatus: 130 << 8), 0)
        XCTAssertEqual(TabSwitchFZFRunner.exitCode(fromWaitStatus: 2), 0)
        XCTAssertEqual(TabSwitchFZFRunner.exitCode(fromWaitStatus: 2 << 8), 2)
        XCTAssertEqual(TabSwitchFZFRunner.exitCode(fromWaitStatus: 15), 143)
        XCTAssertEqual(TabSwitchFZFRunner.exitCode(fromWaitStatus: 130 << 8, forwardedSIGTERM: true), 130)
        XCTAssertEqual(TabSwitchFZFRunner.exitCode(fromWaitStatus: 2, forwardedSIGTERM: true), 130)
    }

    private func extractBindValues(args: [String]) -> [String] {
        var values: [String] = []
        var index = 0

        while index < args.count {
            if args[index] == "--bind", index + 1 < args.count {
                values.append(args[index + 1])
                index += 2
            } else {
                index += 1
            }
        }

        return values
    }

    private func optionValue(args: [String], option: String) -> String? {
        guard let index = args.firstIndex(of: option), index + 1 < args.count else {
            return nil
        }
        return args[index + 1]
    }
}
