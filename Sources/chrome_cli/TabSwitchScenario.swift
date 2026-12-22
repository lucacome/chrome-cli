import Darwin
import Foundation

enum TabSwitchMode: String {
    case all
    case duplicates

    var prompt: String {
        switch self {
        case .all:
            return "tabs> "
        case .duplicates:
            return "duplicates> "
        }
    }
}

struct TabSwitchScenario {
    static let controls = "enter: activate | ctrl-x: close | ctrl-r: refresh | ctrl-d: duplicates | ctrl-y: copy id | ctrl-u: copy url | esc/ctrl-c: quit"
    private static let incrementalCacheWriteInterval = 25

    private let service: TabServicing
    private let cache: TabSwitchCache
    private let writeLine: (String) -> Void

    init(
        service: TabServicing,
        cache: TabSwitchCache,
        writeLine: @escaping (String) -> Void = TabSwitchScenario.writeLine
    ) {
        self.service = service
        self.cache = cache
        self.writeLine = writeLine
    }

    func emitRows(mode: TabSwitchMode, live: Bool) throws {
        DebugLog.write("tabs switch scenario: start mode=\(mode.rawValue) live=\(live) bundleId=\(service.browserMetadata.bundleId)")

        if live {
            switch mode {
            case .all:
                _ = try fetchFreshRows(incrementalCacheWrites: true) { row in
                    self.writeLine(row.tsvLine)
                }
            case .duplicates:
                try fetchAndEmitFreshDuplicates()
            }
            return
        }

        let cachedRows = try cache.readRows()
        DebugLog.write("tabs switch scenario: cachedRows=\(cachedRows.count)")
        if mode == .duplicates {
            if cachedRows.isEmpty {
                try fetchAndEmitFreshDuplicates()
            } else {
                emit(duplicateRows(from: cachedRows))
            }
        } else {
            emit(uniqueRows(cachedRows))
        }
    }

    func refreshCache() throws {
        DebugLog.write("tabs switch refresh: start bundleId=\(service.browserMetadata.bundleId)")
        let rows = try fetchFreshRows()
        try cache.writeRows(rows)
        DebugLog.write("tabs switch refresh: done freshRowsForCache=\(rows.count) cachePath=\(cache.fileURL.path)")
    }

    static func header(mode: TabSwitchMode, cache: TabSwitchCache) -> String {
        "\(controls) | mode: \(mode.rawValue) | cache: \(cache.ageLabel())"
    }

    static func writeLine(_ line: String) {
        FileHandle.standardOutput.write(Data(line.utf8))
        FileHandle.standardOutput.write(Data("\n".utf8))
        fflush(stdout)
    }

    private func fetchAndEmitFreshDuplicates() throws {
        let rows = try fetchFreshRows()
        writeCacheBestEffort(rows, phase: "final")
        emit(duplicateRows(from: rows))
    }

    private func fetchFreshRows(
        incrementalCacheWrites: Bool = false,
        emit: ((TabSwitchRow) -> Void)? = nil
    ) throws -> [TabSwitchRow] {
        var freshRows: [TabSwitchRow] = []
        var seenCompositeIDs: Set<String> = []
        var streamedTabs = 0

        try service.streamTabs { tab in
            streamedTabs += 1
            let row = TabSwitchRow(tab: tab)
            guard seenCompositeIDs.insert(row.compositeId).inserted else {
                return
            }

            freshRows.append(row)
            if incrementalCacheWrites, freshRows.count == 1 || freshRows.count % Self.incrementalCacheWriteInterval == 0 {
                writeCacheBestEffort(freshRows, phase: "incremental")
            }
            emit?(row)
        }

        if incrementalCacheWrites {
            writeCacheBestEffort(freshRows, phase: "final")
        }
        DebugLog.write(
            "tabs switch scenario: streamedTabs=\(streamedTabs) freshRows=\(freshRows.count) cachePath=\(cache.fileURL.path)"
        )
        return freshRows
    }

    private func writeCacheBestEffort(_ rows: [TabSwitchRow], phase: String) {
        do {
            try cache.writeRows(rows)
        } catch {
            DebugLog.write(
                "tabs switch scenario: \(phase) cache write failed at count=\(rows.count) error=\(error.localizedDescription)"
            )
        }
    }

    private func emit(_ rows: [TabSwitchRow]) {
        for row in rows {
            writeLine(row.tsvLine)
        }
    }

    private func uniqueRows(_ rows: [TabSwitchRow]) -> [TabSwitchRow] {
        var seenCompositeIDs: Set<String> = []
        return rows.filter { seenCompositeIDs.insert($0.compositeId).inserted }
    }

    private func duplicateRows(from rows: [TabSwitchRow]) -> [TabSwitchRow] {
        var counts: [String: Int] = [:]
        for row in rows {
            guard let key = Self.duplicateKey(for: row) else {
                continue
            }
            counts[key, default: 0] += 1
        }

        return rows.filter { row in
            guard let key = Self.duplicateKey(for: row) else {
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
