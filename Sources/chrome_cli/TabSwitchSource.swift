import Darwin
import Foundation

struct TabSwitchSource {
    private static let incrementalCacheWriteInterval = 25
    private let service: TabServicing
    private let cache: TabSwitchCache
    private let writeLine: (String) -> Void

    init(
        service: TabServicing,
        cache: TabSwitchCache,
        writeLine: @escaping (String) -> Void = TabSwitchSource.defaultWriteLine
    ) {
        self.service = service
        self.cache = cache
        self.writeLine = writeLine
    }

    func emitRowsToStdout() throws {
        DebugLog.write("tabs switch source: start bundleId=\(service.browserMetadata.bundleId)")
        var seenCompositeIDs: Set<String> = []
        var emittedRows = 0

        let cachedRows = try cache.readRows()
        // Cache-only by design: fzf's load binding runs _switch-source-live once to cover an empty or invalid cache.
        DebugLog.write("tabs switch source: cachedRows=\(cachedRows.count)")
        for row in cachedRows {
            guard seenCompositeIDs.insert(row.compositeId).inserted else {
                continue
            }

            writeLine(row.tsvLine)
            emittedRows += 1
        }

        DebugLog.write("tabs switch source: returning cached rows only emittedRows=\(emittedRows)")
    }

    func emitRowsToStdoutLive() throws {
        DebugLog.write("tabs switch source live: start bundleId=\(service.browserMetadata.bundleId)")
        var seenCompositeIDs: Set<String> = []
        var emittedRows = 0

        DebugLog.write("tabs switch source live: cachedRows=0 (live-only mode)")

        try emitLiveRows(
            seenCompositeIDs: &seenCompositeIDs,
            emittedRows: &emittedRows,
            logPrefix: "tabs switch source live"
        )
    }

    func emitDuplicateRowsToStdout() throws {
        DebugLog.write("tabs switch duplicate source: start bundleId=\(service.browserMetadata.bundleId)")
        let cachedRows = try cache.readRows()
        DebugLog.write("tabs switch duplicate source: cachedRows=\(cachedRows.count)")

        if !cachedRows.isEmpty {
            let duplicateRows = Self.duplicateRows(from: cachedRows)
            for row in duplicateRows {
                writeLine(row.tsvLine)
            }
            DebugLog.write("tabs switch duplicate source: returning cached duplicate rows emittedRows=\(duplicateRows.count)")
            return
        }

        try emitDuplicateRowsToStdoutLive(logPrefix: "tabs switch duplicate source")
    }

    func emitDuplicateRowsToStdoutLive() throws {
        try emitDuplicateRowsToStdoutLive(logPrefix: "tabs switch duplicate source live")
    }

    private func emitLiveRows(
        seenCompositeIDs: inout Set<String>,
        emittedRows: inout Int,
        logPrefix: String
    ) throws {
        var freshRows: [TabSwitchRow] = []
        var freshSeenIDs: Set<String> = []
        var streamedTabs = 0
        var emittedFreshRows = 0

        try service.streamTabs { tab in
            streamedTabs += 1
            let row = TabSwitchRow(tab: tab)

            if freshSeenIDs.insert(row.compositeId).inserted {
                freshRows.append(row)
                if freshRows.count == 1 || freshRows.count % Self.incrementalCacheWriteInterval == 0 {
                    do {
                        try cache.writeRows(freshRows)
                    } catch {
                        DebugLog.write("\(logPrefix): incremental cache write failed at count=\(freshRows.count) error=\(error.localizedDescription)")
                    }
                }
            }

            if seenCompositeIDs.insert(row.compositeId).inserted {
                writeLine(row.tsvLine)
                emittedRows += 1
                emittedFreshRows += 1
            }
        }

        do {
            try cache.writeRows(freshRows)
        } catch {
            DebugLog.write("\(logPrefix): final cache write failed count=\(freshRows.count) error=\(error.localizedDescription)")
        }
        DebugLog.write(
            "\(logPrefix): done streamedTabs=\(streamedTabs) emittedRows=\(emittedRows) emittedFreshRows=\(emittedFreshRows) freshRowsForCache=\(freshRows.count) cachePath=\(cache.fileURL.path)"
        )
    }

    private func emitDuplicateRowsToStdoutLive(logPrefix: String) throws {
        DebugLog.write("\(logPrefix): start bundleId=\(service.browserMetadata.bundleId)")
        var freshRows: [TabSwitchRow] = []
        var seenCompositeIDs: Set<String> = []
        var streamedTabs = 0

        try service.streamTabs { tab in
            streamedTabs += 1
            let row = TabSwitchRow(tab: tab)
            if seenCompositeIDs.insert(row.compositeId).inserted {
                freshRows.append(row)
            }
        }

        do {
            try cache.writeRows(freshRows)
        } catch {
            DebugLog.write("\(logPrefix): final cache write failed count=\(freshRows.count) error=\(error.localizedDescription)")
        }

        let duplicateRows = Self.duplicateRows(from: freshRows)
        for row in duplicateRows {
            writeLine(row.tsvLine)
        }

        DebugLog.write(
            "\(logPrefix): done streamedTabs=\(streamedTabs) freshRowsForCache=\(freshRows.count) emittedDuplicateRows=\(duplicateRows.count) cachePath=\(cache.fileURL.path)"
        )
    }

    func refreshCache() throws {
        DebugLog.write("tabs switch refresh: start bundleId=\(service.browserMetadata.bundleId)")
        var freshRows: [TabSwitchRow] = []
        var seenCompositeIDs: Set<String> = []
        var streamedTabs = 0

        try service.streamTabs { tab in
            streamedTabs += 1
            let row = TabSwitchRow(tab: tab)
            if seenCompositeIDs.insert(row.compositeId).inserted {
                freshRows.append(row)
            }
        }

        try cache.writeRows(freshRows)
        DebugLog.write(
            "tabs switch refresh: done streamedTabs=\(streamedTabs) freshRowsForCache=\(freshRows.count) cachePath=\(cache.fileURL.path)"
        )
    }

    private static func defaultWriteLine(_ line: String) {
        FileHandle.standardOutput.write(Data(line.utf8))
        FileHandle.standardOutput.write(Data("\n".utf8))
        fflush(stdout)
    }

    private static func duplicateRows(from rows: [TabSwitchRow]) -> [TabSwitchRow] {
        var counts: [String: Int] = [:]
        for row in rows {
            guard let key = duplicateKey(for: row) else {
                continue
            }
            counts[key, default: 0] += 1
        }

        return rows.filter { row in
            guard let key = duplicateKey(for: row) else {
                return false
            }
            return (counts[key] ?? 0) >= 2
        }
    }

    private static func duplicateKey(for row: TabSwitchRow) -> String? {
        let trimmedURL = row.url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedURL.isEmpty else {
            return nil
        }

        guard let fragmentIndex = trimmedURL.firstIndex(of: "#") else {
            return trimmedURL
        }

        let fragment = trimmedURL[trimmedURL.index(after: fragmentIndex)...]
        // Keep hash-based SPA routes (#/path, #!/path) as part of the URL identity.
        if fragment.hasPrefix("/") || fragment.hasPrefix("!/") {
            return trimmedURL
        }

        let fragmentlessURL = String(trimmedURL[..<fragmentIndex])
        return fragmentlessURL.isEmpty ? nil : fragmentlessURL
    }
}
