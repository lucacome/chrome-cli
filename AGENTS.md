# AGENTS.md

## Project

`chrome-cli` is a SwiftPM-only macOS command line tool (macOS 13+, Swift 5.10 tools) that controls Chromium-based browsers via batched AppleScript run through `NSAppleScript`. `swift-argument-parser` is the only external dependency; avoid adding others.

## Commands

Use the mise tasks so build-time version stamping runs consistently:

- `mise run test` — run the XCTest suite
- `mise run build` — debug build
- `mise run release` — universal release build (arm64 and x86_64)
- `mise run run -- <args>` — run the debug binary
- `mise run lint` (alias `l`) — run `hk check --all`
- `mise run format` (alias `fmt`) — run `hk fix --all`
- `mise run postlint` — fail if formatting or auto-fixes left changes
- `mise run clean` — remove build artifacts and `Sources/chrome_cli/Generated/BuildVersion.generated.swift`
- `mise run install` / `mise run uninstall` — install or remove the release binary
- `mise run bin-path` — print the release binary path

Plain `swift build` and `swift test` also work on a clean checkout via the committed `dev` fallback in `Sources/chrome_cli/BuildVersion.swift`. `Sources/chrome_cli/Generated/BuildVersion.generated.swift` is generated and gitignored; mise tasks overwrite it with the stamped version and pass `-DSTAMPED_BUILD_VERSION`. Never commit or hand-edit it.

## Layout

All source files live in the single `chrome_cli` target under `Sources/chrome_cli/`; tests are in `Tests/chrome_cliTests/`.

- `ChromeCLI.swift` — ArgumentParser commands and `RuntimeEnvironment` injection seams used by tests. Also defines hidden `tabs _switch-*` helper subcommands; do not rename `_switch-source`, `_switch-source-live`, `_switch-source-duplicates`, `_switch-source-duplicates-live`, or `_switch-header` (or their flags) without updating `TabSwitchFZFRunner`. (`_switch-refresh` is a hidden helper not currently invoked by fzf.)
- `BrowserResolver.swift` — browser selection: `--bundle-id` > `--browser brave|chrome` > `auto` (Chrome, then Brave). Resolved bundle IDs must be installed.
- `TabService.swift` — `TabServicing`/`TabAutomating` protocols and tab-not-found mapping. Keep browser automation behind `TabAutomating` so tests use fakes.
- `AppleScriptTabAutomation.swift` — batched AppleScript list/activate/close scripts, descriptor parsing, and error mapping. Escape all interpolated values with the existing AppleScript literal helper; never interpolate raw user data.
- `CLIError.swift` — error cases and exit codes: 2 invalid input, 3 browser unavailable, 4 tab/window not found, 5 scripting/automation failure.
- `OutputFormat.swift`, `TextOutput.swift`, `JSONOutput.swift` — `OUTPUT_FORMAT=json` selection, human text output, and streaming JSON output. Runtime errors are always JSON on stderr; parser/usage errors show help/usage instead.
- `TabSwitchCache.swift` — per-browser TSV cache under `$XDG_CACHE_HOME/chrome-cli` or `~/.cache/chrome-cli`. It is validated by schema version, browser PID, and 24h max age. Bump `cacheSchemaVersion` when the row format changes.
- `TabSwitchSource.swift`, `TabSwitchModels.swift`, `TabSwitchHeader.swift`, `TabSwitchCacheAge.swift` — tab row construction, duplicate detection (URLs compared after stripping `#fragment`), cache reads/writes, and header/cache-age text.
- `TabSwitchFZFRunner.swift`, `ShellEscaping.swift` — fzf argument/binding construction and shell escaping for commands embedded in fzf actions. Preserve quoting when changing bindings.
- `DebugLog.swift` — `CHROME_CLI_DEBUG` logging to `CHROME_CLI_DEBUG_LOG`, else `$XDG_STATE_HOME/chrome-cli/chrome-cli.debug.log`, else `~/Library/Logs/chrome-cli/chrome-cli.debug.log`, else temp dir. Log files are created 0600; an existing symlink at the log file path or at the immediate log directory is refused, but symlinked ancestor directories are not checked (a dangling symlink at the log file path is replaced by a regular file).
- `ToolLocator.swift` — resolves `fzf` and `pbcopy` from `PATH` for `tabs switch`.

## Tooling

- `hk.pkl` amends the shared config in `lucacome/common` and adds Swift (`swiftlint`, `swiftformat`) and shell (`shfmt`, `shellcheck`) steps. Check `lucacome/common` for shared linters and hooks.
- `.swiftformat` controls automatic formatting; `.swiftlint.yml` disables `trailing_comma` because SwiftFormat owns that formatting decision and relaxes size limits for the existing codebase.
- Run `mise run format` after lint fixes; it uses `hk fix --all`. Pre-commit hooks run the same shared checks and require `hk install` once per clone.

## Testing

- Use XCTest with `@testable import chrome_cli`.
- Never drive a real browser in tests. Inject `TabAutomating` fakes, initializer dependencies (closures such as `execute`, `isRunning`, `writeLine`, `now`, plus injected values like `fileManager` and `environment`), or override `RuntimeEnvironment` hooks and call `RuntimeEnvironment.reset()` in `tearDown`.
- Add or update tests for behavior changes, especially AppleScript escaping/parsing, fzf binding arguments, cache validation, duplicate detection, output formatting, and exit-code mapping.
- Run `mise run test` and `mise run lint` before finishing. If you change user-facing flags, output, environment variables, debug log paths, wrapper scripts, or release workflow behavior, update `README.md` to match.
