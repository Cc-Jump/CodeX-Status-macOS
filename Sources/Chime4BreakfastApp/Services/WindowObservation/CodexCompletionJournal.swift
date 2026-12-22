import CoreServices
import Foundation

struct CodexJournalEvent: Equatable, Sendable {
    enum Kind: String, Sendable { case started, completed, aborted }
    let kind: Kind
    let sessionID: String
    let turnID: String
    let timestamp: Date
    var turnKey: String { sessionID + ":" + turnID }
    func isFresh(at now: Date) -> Bool { (0...600).contains(now.timeIntervalSince(timestamp)) }
}

/// Reads append-only completion metadata. Never persists or logs message bodies.
/// Startup seeks past history; desktop main sessions only, never CLI/subagents.
struct CodexJournalReader {
    private struct Cursor {
        let sessionID: String
        var offset: UInt64
        var pending = Data()
        var skippingOversize = false
        var modified: Date
        let fileNumber: UInt64
    }
    /// A dormant file only needs its last safe byte offset. Header identity
    /// is checked again on promotion, and no message fragments are retained.
    private struct Checkpoint {
        let url: URL
        let offset: UInt64
        let fileNumber: UInt64
    }
    private static let activeLimit = 64
    private static let standbyLimit = 512
    private static let candidateLimit = activeLimit + standbyLimit
    private var standby: [Checkpoint] = []
    private var nextStandby = 0
    let root: URL
    private var files: [URL: Cursor] = [:]
    private var directoryDates: [URL: Date] = [:]
    private var dayCache: (local: TimeZone, valid: Range<Date>, days: Set<URL>)?
    private var pendingFiles: [URL: Bool] = [:]
    private var seen = Set<String>()
    private var seenOrder: [String] = []
    private var startedAt = Date.distantFuture
    private(set) var active = false
    private let maximumLine = 1_048_576
    init(root: URL) { self.root = root }

    mutating func start(at now: Date, captureSince: Date? = nil) -> Bool {
        self = CodexJournalReader(root: root)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory), isDirectory.boolValue,
              FileManager.default.isReadableFile(atPath: root.path) else { return false }
        active = true
        startedAt = captureSince ?? now
        // Include old-date files still used by long-lived desktop chats.
        if let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) {
            var recent: [(URL, Date)] = []
            for case let url as URL in enumerator where url.pathExtension == "jsonl" {
                guard let v = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]), v.isRegularFile == true else { continue }
                recent.append((url, v.contentModificationDate ?? .distantPast))
                if recent.count >= 2 * Self.candidateLimit {
                    recent = Array(recent.sorted { $0.1 > $1.1 }.prefix(Self.candidateLimit))
                }
            }
            for (url, modified) in recent.sorted(by: { $0.1 > $1.1 }).prefix(Self.candidateLimit) {
                if files.count < Self.activeLimit {
                    let skipHistory = captureSince == nil || modified < startedAt
                    if !track(url, ignoreHistory: skipHistory), pendingFiles.count < Self.activeLimit {
                        pendingFiles[url] = skipHistory
                    }
                } else if let snapshot = checkpoint(url) {
                    standby.append(snapshot)
                    if standby.count == Self.standbyLimit { break }
                }
            }
        }
        return true
    }

    mutating func stop() { self = CodexJournalReader(root: root) }

    mutating func poll(now: Date, changed: Set<URL> = []) -> [CodexJournalEvent] {
        guard active else { return [] }
        discover(now: now, changed: changed)
        var events: [CodexJournalEvent] = []
        for url in Array(files.keys) {
            guard var cursor = files[url], let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
                  attributes[.type] as? FileAttributeType == .typeRegular,
                  let size = attributes[.size] as? NSNumber else { files[url] = nil; continue }
            let length = size.uint64Value
            if length < cursor.offset || (attributes[.systemFileNumber] as? NSNumber)?.uint64Value != cursor.fileNumber {
                files[url] = nil
                if !track(url, ignoreHistory: false), pendingFiles.count < Self.activeLimit { pendingFiles[url] = false }
                continue
            }
            guard length > cursor.offset else { continue }
            guard let handle = try? FileHandle(forReadingFrom: url) else { continue }
            defer { try? handle.close() }
            do {
                try handle.seek(toOffset: cursor.offset)
                // Bound work and partial-record memory, even for giant tool output.
                let data = try handle.read(upToCount: 4 * maximumLine) ?? Data()
                cursor.offset += UInt64(data.count)
                cursor.modified = attributes[.modificationDate] as? Date ?? now
                var start = data.startIndex
                while start < data.endIndex {
                    let newline = data[start...].firstIndex(of: 10)
                    let end = newline ?? data.endIndex
                    if !cursor.skippingOversize {
                        if cursor.pending.count + data.distance(from: start, to: end) <= maximumLine {
                            cursor.pending.append(contentsOf: data[start..<end])
                        } else { cursor.pending.removeAll(); cursor.skippingOversize = true }
                    }
                    guard let newline else { break }
                    if !cursor.skippingOversize, let event = Self.decode(cursor.pending, sessionID: cursor.sessionID),
                       event.timestamp >= startedAt, event.timestamp <= now.addingTimeInterval(5) {
                        let key = event.turnKey + ":" + event.kind.rawValue
                        if seen.insert(key).inserted {
                            seenOrder.append(key); events.append(event)
                            if seenOrder.count > 512 { seen.remove(seenOrder.removeFirst()) }
                        }
                    }
                    cursor.pending = Data(); cursor.skippingOversize = false
                    start = data.index(after: newline)
                }
            } catch { /* Retry from the last confirmed cursor on the next tick. */ }
            files[url] = cursor
        }
        return events.sorted { $0.timestamp < $1.timestamp }
    }

    private func checkpoint(_ url: URL) -> Checkpoint? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? NSNumber,
              let number = attributes[.systemFileNumber] as? NSNumber else { return nil }
        return Checkpoint(url: url, offset: size.uint64Value, fileNumber: number.uint64Value)
    }

    @discardableResult
    private mutating func removeStandby(at index: Int) -> Checkpoint {
        let previous = standby.remove(at: index)
        if index < nextStandby { nextStandby -= 1 }
        if nextStandby >= standby.count { nextStandby = 0 }
        return previous
    }

    /// The set only changes at a UTC or local midnight or a time-zone change.
    mutating func sessionDays(at now: Date, local: TimeZone = .current) -> Set<URL> {
        if let dayCache, dayCache.local == local, dayCache.valid.contains(now) { return dayCache.days }
        var days = Set<URL>()
        var start = Date.distantPast
        var end = Date.distantFuture
        var calendar = Calendar(identifier: .gregorian)
        for zone in [TimeZone.gmt, local] {
            calendar.timeZone = zone
            guard let today = calendar.dateInterval(of: .day, for: now) else { continue }
            start = max(start, today.start)
            end = min(end, today.end)
            // The instant before the start of today is in the previous
            // calendar day even across 23-hour and 25-hour DST transitions.
            for date in [today.start, today.start.addingTimeInterval(-1)] {
                let parts = calendar.dateComponents([.year, .month, .day], from: date)
                guard let year = parts.year, let month = parts.month, let day = parts.day else { continue }
                let path = String(format: "%04d/%02d/%02d", year, month, day)
                days.insert(root.appendingPathComponent(path))
            }
        }
        dayCache = (local, start..<end, days)
        return days
    }

    private mutating func discover(now: Date, changed: Set<URL>) {
        // A write does not change the parent directory's modification date.
        // File events cover every day, even paths outside the standby cache.
        // A rotating budget also covers coalesced or unavailable file events.
        var candidates = changed
        for _ in 0..<min(8, standby.count) {
            let old = standby[nextStandby]
            guard let current = checkpoint(old.url) else {
                removeStandby(at: nextStandby)
                continue
            }
            nextStandby = (nextStandby + 1) % standby.count
            if current.fileNumber != old.fileNumber || current.offset != old.offset {
                candidates.insert(old.url)
            }
        }
        for (url, ignoreHistory) in pendingFiles {
            if checkpoint(url) == nil || track(url, ignoreHistory: ignoreHistory) { pendingFiles[url] = nil }
        }
        for url in candidates where files[url] == nil && pendingFiles[url] == nil {
            guard checkpoint(url) != nil else { continue }
            if !track(url, ignoreHistory: false), pendingFiles.count < Self.activeLimit { pendingFiles[url] = false }
        }
        let days = sessionDays(at: now)
        directoryDates = directoryDates.filter { days.contains($0.key) }
        for day in days {
            // URL resource values may be cached with the directory URLs.
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: day.path),
                  let date = attributes[.modificationDate] as? Date,
                  directoryDates[day] != date else { continue }
            directoryDates[day] = date
            let dormant = Set(standby.map(\.url))
            for url in (try? FileManager.default.contentsOfDirectory(at: day, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] where url.pathExtension == "jsonl" && files[url] == nil {
                guard !dormant.contains(url), pendingFiles[url] == nil, !candidates.contains(url),
                      let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                      modified >= startedAt else { continue }
                if !track(url, ignoreHistory: false), pendingFiles.count < Self.activeLimit { pendingFiles[url] = false }
            }
        }
    }

    /// false means a newly created header is incomplete and must be retried.
    private mutating func track(_ url: URL, ignoreHistory: Bool) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        var header = Data()
        var complete = false
        while header.count < maximumLine {
            guard let part = try? handle.read(upToCount: 4096), !part.isEmpty else { break }
            if let newline = part.firstIndex(of: 10) { header.append(contentsOf: part[..<newline]); complete = true; break }
            header.append(part)
        }
        guard complete else { return header.count >= maximumLine }
        var previous: Checkpoint?
        if let index = standby.firstIndex(where: { $0.url == url }) {
            previous = removeStandby(at: index)
        }
        guard let record = (try? JSONSerialization.jsonObject(with: header)) as? [String: Any], record["type"] as? String == "session_meta",
              let metadata = record["payload"] as? [String: Any], metadata["source"] as? String == "vscode",
              let origin = metadata["originator"] as? String, ["Codex Desktop", "codex_work_desktop"].contains(origin),
              metadata["thread_source"] == nil || ["user", "agent_created_thread"].contains(metadata["thread_source"] as? String ?? ""),
              let sessionID = metadata["id"] as? String, UUID(uuidString: sessionID) != nil,
              let attributes = try? FileManager.default.attributesOfItem(atPath: url.path), let size = attributes[.size] as? NSNumber,
              let number = attributes[.systemFileNumber] as? NSNumber else { return true }
        var offset: UInt64 = 0
        var skipPartialLine = false
        if ignoreHistory {
            offset = size.uint64Value
        } else if let previous, previous.fileNumber == number.uint64Value, previous.offset <= size.uint64Value {
            offset = previous.offset
        } else if size.uint64Value > 4 * maximumLine {
            // For cold paths beyond the checkpoint budget only inspect the
            // latest bounded tail, skipping its possibly incomplete first line.
            offset = size.uint64Value - UInt64(4 * maximumLine) - 1
            skipPartialLine = true
        }
        if files.count >= Self.activeLimit, let (oldest, prior) = files.min(by: { $0.value.modified < $1.value.modified }) {
            files[oldest] = nil
            if standby.count == Self.standbyLimit { removeStandby(at: 0) }
            standby.append(Checkpoint(url: oldest, offset: prior.offset - UInt64(prior.pending.count), fileNumber: prior.fileNumber))
        }
        files[url] = Cursor(sessionID: sessionID, offset: offset, skippingOversize: skipPartialLine,
                            modified: attributes[.modificationDate] as? Date ?? .distantPast, fileNumber: number.uint64Value)
        return true
    }

    private static func decode(_ data: Data, sessionID: String) -> CodexJournalEvent? {
        guard let record = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], record["type"] as? String == "event_msg",
              let payload = record["payload"] as? [String: Any], let type = payload["type"] as? String,
              let turnID = payload["turn_id"] as? String, UUID(uuidString: turnID) != nil,
              let rawTime = record["timestamp"] as? String else { return nil }
        let kind: CodexJournalEvent.Kind
        switch type { case "task_started": kind = .started; case "task_complete": kind = .completed; case "turn_aborted": kind = .aborted; default: return nil }
        let formatter = ISO8601DateFormatter(); formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let timestamp = formatter.date(from: rawTime) ?? ISO8601DateFormatter().date(from: rawTime)
        guard let timestamp else { return nil }
        return CodexJournalEvent(kind: kind, sessionID: sessionID, turnID: turnID, timestamp: timestamp)
    }
}

/// The event stream and poller run on the same queue. The callback only
/// collects paths. The reader validates the session source before use.
private final class JournalChangeStream {
    private final class Batch {
        var paths = Set<URL>()
    }

    private let stream: FSEventStreamRef
    private let batch = Batch()
    private let running: Bool

    init?(root: URL, queue: DispatchQueue) {
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(batch).toOpaque(),
            retain: { info in
                guard let info else { return nil }
                return UnsafeRawPointer(Unmanaged<Batch>.fromOpaque(info).retain().toOpaque())
            },
            release: { info in
                if let info { Unmanaged<Batch>.fromOpaque(info).release() }
            },
            copyDescription: nil
        )
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer)
        guard let stream = FSEventStreamCreate(nil, { _, info, count, raw, flags, _ in
            guard let info else { return }
            let batch = Unmanaged<Batch>.fromOpaque(info).takeUnretainedValue()
            let names = raw.assumingMemoryBound(to: UnsafePointer<CChar>.self)
            for index in 0..<count where flags[index] & UInt32(kFSEventStreamEventFlagItemIsFile) != 0 {
                if batch.paths.count >= 64 { break }
                let path = String(cString: names[index])
                if path.hasSuffix(".jsonl") { batch.paths.insert(URL(fileURLWithPath: path)) }
            }
        }, &context, [root.path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.2, flags)
        else { return nil }
        self.stream = stream
        FSEventStreamSetDispatchQueue(stream, queue)
        running = FSEventStreamStart(stream)
    }

    func drain() -> Set<URL> {
        let paths = batch.paths
        batch.paths.removeAll()
        return paths
    }

    deinit {
        if running { FSEventStreamStop(stream) }
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }
}

/// Serial, bounded reader off the UI thread; no permanent helper process/hooks.
final class CodexCompletionJournal: @unchecked Sendable {
    private let queue = DispatchQueue(label: "io.github.cc-jump.codex-status.completion", qos: .utility)
    private var reader: CodexJournalReader
    private var timer: DispatchSourceTimer?
    private var changes: JournalChangeStream?
    init(root: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/sessions")) { reader = CodexJournalReader(root: root) }
    deinit { timer?.cancel() }
    func start(since: Date? = nil, handler: @escaping @Sendable ([CodexJournalEvent]) -> Void) -> Bool {
        queue.sync {
            timer?.cancel(); timer = nil
            changes = nil
            guard FileManager.default.isReadableFile(atPath: reader.root.path) else { return false }
            changes = JournalChangeStream(root: reader.root, queue: queue)
            guard reader.start(at: Date(), captureSince: since) else { changes = nil; return false }
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + .milliseconds(250), repeating: .milliseconds(500), leeway: .milliseconds(100))
            timer.setEventHandler { [weak self] in
                guard let self else { return }
                let events = self.reader.poll(now: Date(), changed: self.changes?.drain() ?? [])
                if !events.isEmpty { handler(events) }
            }
            self.timer = timer; timer.resume()
            return true
        }
    }
    func stop() { queue.sync { timer?.cancel(); timer = nil; changes = nil; reader.stop() } }
}
