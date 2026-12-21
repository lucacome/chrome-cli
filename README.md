# chrome-cli

## Overview

`chrome-cli` is a native Swift command line tool for controlling Chromium-based browsers on macOS.
It is a SwiftPM-only package that talks to browsers through batched AppleScript run with `NSAppleScript`
(no ScriptingBridge dependency). Automation requires granting the terminal or CLI permission to control the
browser in System Settings → Privacy & Security → Automation.

## Requirements

- macOS 13.0+
- Swift 5.10+
- mise (for build/test tasks)

## Build

Use `mise run` tasks so build-time version stamping runs consistently. A plain `swift build` also works and reports `dev` as its version.

```bash
mise run test
mise run release
```

Release builds are universal (arm64 and x86_64). Binary path:

```bash
mise run bin-path
```

Other tasks include `mise run build`, `mise run test`, `mise run lint`, `mise run format`, `mise run run -- <args>`, `mise run clean`, `mise run install`, and `mise run uninstall`.

Linting and formatting use `hk` with the shared config from `lucacome/common`, plus SwiftLint, SwiftFormat, `shfmt`, and `shellcheck`. Run `mise run lint` / `mise run format`, and `hk install` once to enable the pre-commit hooks.

## Browser Resolution

`chrome-cli` resolves the target browser using the following order:

1. `--bundle-id` (explicit override)
2. `--browser brave|chrome`
3. `--browser auto` (default): Chrome first, Brave fallback

Examples:

```bash
chrome-cli --browser auto tabs list
chrome-cli --browser chrome tabs list
chrome-cli --bundle-id org.chromium.Chromium tabs list
```

## Command Surface

```bash
chrome-cli help
chrome-cli [--browser <auto|brave|chrome>] [--bundle-id <id>] tabs list
chrome-cli [--browser <auto|brave|chrome>] [--bundle-id <id>] tabs activate --window-id <id> --tab-id <id>
chrome-cli [--browser <auto|brave|chrome>] [--bundle-id <id>] tabs close --window-id <id> --tab-id <id>
chrome-cli [--browser <auto|brave|chrome>] [--bundle-id <id>] tabs switch
chrome-cli version
```

## Output

Default output is human-readable text.
Set `OUTPUT_FORMAT=json` to get JSON output.

### `tabs list` (default text)

```text
[101:1001] README - https://github.com
```

`tabs list` prints rows in browser order after the batched AppleScript scan completes.

### `tabs activate` (default text)

```text
Activated [101:1001]
```

### `tabs close` (default text)

```text
Closed [101:1001]
```

### `tabs switch`

Interactive fuzzy picker powered by `fzf`; requires an interactive terminal.

- `Enter`: activate selected tab and keep picker open
- `Ctrl-X`: close selected tab and remove it from the current list (reloads live rows in duplicate mode)
- `Ctrl-R`: refresh rows from live tabs (keeps current list until refresh completes)
- `Ctrl-D`: toggle duplicate-only tabs (URLs matching after removing `#fragment`)
- `Ctrl-Y`: copy `<windowId>:<tabId>` to clipboard
- `Ctrl-U`: copy selected tab URL to clipboard
- `Esc`, `Ctrl-C`: quit

Rows are cached per browser under `$XDG_CACHE_HOME/chrome-cli` (when `XDG_CACHE_HOME` is set),
otherwise `~/.cache/chrome-cli`, or `NSTemporaryDirectory()/chrome-cli` if neither variable is set,
and refreshed from live tabs on startup. `tabs switch` prints no success payload and exits with
an error on non-TTY stdin/stdout.

### `version`

```text
v2.0.0-3-gabc1234
```

Version stamping is mise-driven and happens at build time via a generated source file
(`Sources/chrome_cli/Generated/BuildVersion.generated.swift`), which is intentionally untracked.
`mise run build`/`mise run release` inject version metadata from `git describe --tags --always --dirty`.
Plain `swift build` uses the committed `dev` fallback in `Sources/chrome_cli/BuildVersion.swift`.
If no git metadata is available, the fallback version is `dev`.

## Error Contract

Runtime errors are emitted as JSON on stderr:

```json
{
  "error": {
    "code": 4,
    "message": "Could not find tab 1001 in window 101."
  }
}
```

Exit codes:

- `2`: invalid CLI input
- `3`: browser unavailable
- `4`: tab/window not found
- `5`: scripting or automation failure

Parser/usage errors (unknown command, missing required args, invalid flags) show usage/help text instead of JSON error payloads.

## Interactive Dependencies

`tabs switch` requires an interactive terminal plus:

- `fzf`
- `pbcopy`

## Debug Logging

Set `CHROME_CLI_DEBUG=1` (also accepts `true`, `yes`, `on`) to enable debug logs.

Default log path:

- `$XDG_STATE_HOME/chrome-cli/chrome-cli.debug.log` when `XDG_STATE_HOME` is set
- otherwise `~/Library/Logs/chrome-cli/chrome-cli.debug.log`
- if neither can be resolved, `NSTemporaryDirectory()/chrome-cli.debug.log`

Override the path with `CHROME_CLI_DEBUG_LOG=/path/to/log.txt` (tilde is expanded).

Example:

```bash
log_file="${TMPDIR:-/tmp}/chrome-cli.debug.log"
CHROME_CLI_DEBUG=1 CHROME_CLI_DEBUG_LOG="$log_file" ./.build/debug/chrome-cli tabs switch
tail -f "$log_file"
```

## Wrapper Scripts

Wrapper scripts in [scripts](scripts) invoke the binary with `--bundle-id` (expecting `chrome-cli` on `PATH`):

- `brave-cli`
- `chrome-canary-cli`
- `chromium-cli`
- `edge-cli`
- `vivaldi-cli`
- `arc-cli`

Each wrapper calls:

```bash
chrome-cli --bundle-id <target-bundle-id> "$@"
```

## Release Pipeline

`.github/workflows/ci.yml` runs on pushes to `main`, pull requests, and version tags:

1. runs `mise run test`
2. builds the debug binary on branch/PR runs; builds a universal release binary on tags
3. on tags, packages the release artifact, publishes the release, and uploads the tarball and checksum
4. on tags, opens a Homebrew formula bump PR for `chrome-cli` in `lucacome/homebrew-tap`

The workflow uses `lucacome/draft-release` to create/update the draft release and publishes it on tags.
Release assets include `chrome-cli-<tag>-macos.tar.gz` and `chrome-cli-<tag>-macos.sha256.txt`.

### Required GitHub Configuration

Set this repository secret:

- `HOMEBREW_TAP_GITHUB_TOKEN`: a personal access token with `public_repo` + `workflow` scopes
(or equivalent write access to `lucacome/homebrew-tap`)

The tap repo (`lucacome/homebrew-tap`) and formula name (`chrome-cli`) are configured in the workflow.

### Triggering a Release

Push a version tag:

```bash
git tag v2.0.1
git push origin v2.0.1
```

The workflow will publish release artifacts and open a formula bump PR in the tap repo.

Release tarballs include:

- `chrome-cli`
- `scripts/` (browser wrapper scripts such as `brave-cli`, `chromium-cli`, and `edge-cli`)
