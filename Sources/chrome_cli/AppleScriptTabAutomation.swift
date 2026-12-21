import AppKit
import Foundation

enum AppleScriptExecutor {
    static func run(_ source: String) throws -> NSAppleEventDescriptor {
        guard let script = NSAppleScript(source: source) else {
            throw CLIError.scriptFailure("Failed to compile AppleScript.")
        }

        var errorInfo: NSDictionary?
        let result = script.executeAndReturnError(&errorInfo)
        if let errorInfo {
            throw CLIError.scriptFailure(errorMessage(from: errorInfo))
        }
        return result
    }

    private static func errorMessage(from errorInfo: NSDictionary) -> String {
        let number = (errorInfo[NSAppleScript.errorNumber] as? NSNumber)?.intValue
        let message = (errorInfo[NSAppleScript.errorBriefMessage] as? String)
            ?? (errorInfo[NSAppleScript.errorMessage] as? String)
            ?? "AppleScript failed."

        let prefix = number == -1743 ? "Automation permission denied: " : ""
        let suffix = number.map { " (error \($0))" } ?? ""
        return "\(prefix)\(message)\(suffix)"
    }
}

final class AppleScriptTabAutomation: TabAutomating {
    private let bundleId: String
    private let execute: (String) throws -> NSAppleEventDescriptor
    private let isRunning: () -> Bool

    init(
        bundleId: String,
        execute: ((String) throws -> NSAppleEventDescriptor)? = nil,
        isRunning: (() -> Bool)? = nil
    ) {
        self.bundleId = bundleId
        self.execute = execute ?? AppleScriptExecutor.run
        self.isRunning = isRunning ?? {
            !NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).isEmpty
        }
    }

    func listTabs() throws -> [TabRecord] {
        var records: [TabRecord] = []
        try streamTabs { records.append($0) }
        return records
    }

    func streamTabs(_ emit: (TabRecord) throws -> Void) throws {
        try requireRunning()
        // NSAppleScript returns one descriptor after the script completes; rows emit after the batched scan.
        let descriptor = try execute(listScript())
        for record in try Self.parseTabs(descriptor) {
            try emit(record)
        }
    }

    func activateTab(windowId: Int, tabId: Int) throws -> Bool {
        try requireRunning()
        let descriptor = try execute(activateScript(windowId: windowId, tabId: tabId))
        return descriptor.booleanValue
    }

    func closeTab(windowId: Int, tabId: Int) throws -> Bool {
        try requireRunning()
        let descriptor = try execute(closeScript(windowId: windowId, tabId: tabId))
        return descriptor.booleanValue
    }

    private func requireRunning() throws {
        guard isRunning() else {
            throw CLIError.browserUnavailable("Browser '\(bundleId)' is not running.")
        }
    }

    private func listScript() -> String {
        """
        tell application id \(Self.appleScriptString(bundleId))
            set output to {}
            repeat with w in windows
                set windowId to (id of w) as text
                set windowName to (name of w) as text
                set tabProperties to properties of tabs of w
                repeat with tabPropertiesItem in tabProperties
                    set end of output to {windowId, windowName, ((id of tabPropertiesItem) as text), ((title of tabPropertiesItem) as text), ((URL of tabPropertiesItem) as text)}
                end repeat
            end repeat
            return output
        end tell
        """
    }

    private func activateScript(windowId: Int, tabId: Int) -> String {
        """
        tell application id \(Self.appleScriptString(bundleId))
            set matchingWindows to (windows whose id is "\(windowId)")
            if (count of matchingWindows) is 0 then return false
            set w to item 1 of matchingWindows
            set tabProperties to properties of tabs of w
            set tabIndex to 0
            repeat with i from 1 to count of tabProperties
                set tabItem to item i of tabProperties
                if ((id of tabItem) as text) = "\(tabId)" then
                    set tabIndex to i
                    exit repeat
                end if
            end repeat
            if tabIndex is 0 then return false
            set active tab index of w to tabIndex
            set index of w to 1
            activate
            repeat 6 times
                if frontmost and (count of windows) > 0 then
                    if (id of window 1 is "\(windowId)") and (id of active tab of window 1 is "\(tabId)") then
                        return true
                    end if
                end if
                delay 0.1
            end repeat
            return false
        end tell
        """
    }

    private func closeScript(windowId: Int, tabId: Int) -> String {
        """
        tell application id \(Self.appleScriptString(bundleId))
            set matchingWindows to (windows whose id is "\(windowId)")
            if (count of matchingWindows) is 0 then return false
            set w to item 1 of matchingWindows
            set matchingTabs to (tabs of w whose id is "\(tabId)")
            if (count of matchingTabs) is 0 then return false
            close (item 1 of matchingTabs)
            return true
        end tell
        """
    }

    private static func parseTabs(_ descriptor: NSAppleEventDescriptor) throws -> [TabRecord] {
        var records: [TabRecord] = []
        for index in 0 ..< descriptor.numberOfItems {
            guard
                let row = descriptor.atIndex(index + 1),
                row.numberOfItems >= 5,
                let windowId = Int(row.atIndex(1)?.stringValue ?? ""),
                let tabId = Int(row.atIndex(3)?.stringValue ?? "")
            else {
                throw CLIError.scriptFailure("Unexpected AppleScript tab output.")
            }

            records.append(
                TabRecord(
                    windowId: windowId,
                    windowName: row.atIndex(2)?.stringValue ?? "",
                    tabId: tabId,
                    title: row.atIndex(4)?.stringValue ?? "",
                    url: row.atIndex(5)?.stringValue ?? ""
                )
            )
        }
        return records
    }

    private static func appleScriptString(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }
}
