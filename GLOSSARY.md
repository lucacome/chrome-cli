# chrome-cli

A command line tool for controlling Chromium-based browsers.

## Language

**Tab switch scenario**:
A behavior of the `tabs switch` picker defined by its **tab switch mode** and whether it emits cached rows or scans the browser live.
_Avoid_: picker action, source mode

**Tab switch mode**:
The duplicate-filtering state of the `tabs switch` picker: showing all tabs or only **duplicate tabs**.
_Avoid_: duplicate toggle, prompt state

**Duplicate tab**:
An entry in the current or cached tab list whose address matches another entry's address, ignoring hash fragments except `#/...` and `#!/...` route fragments.
_Avoid_: repeated tab, same-page tab

**Tab switch cache**:
The previously written tab list the picker reads before or alongside a live browser scan.
_Avoid_: history file, saved tabs

**Command runtime**:
The external capabilities supplied to a command as one composition, rather than read from ambient process state.
_Avoid_: global environment, hooks
