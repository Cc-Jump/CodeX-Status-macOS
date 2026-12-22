import XCTest
@testable import Chime4BreakfastApp

final class CodexCompletionJournalTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_792_569_600)
    private var root: URL!
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("chime-journal-tests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }
    private func line(_ type: String, _ payload: [String: Any], at date: Date? = nil) throws -> Data {
        let record: [String: Any] = ["timestamp": ISO8601DateFormatter().string(from: date ?? now), "type": type, "payload": payload]
        var data = try JSONSerialization.data(withJSONObject: record); data.append(10); return data
    }
    private func session(source: Any = "vscode", originator: String = "Codex Desktop", threadSource: String? = nil, inDay: Bool = true) throws -> URL {
        let directory: URL
        if inDay {
            let formatter = DateFormatter(); formatter.timeZone = TimeZone(secondsFromGMT: 0); formatter.dateFormat = "yyyy/MM/dd"
            directory = root.appendingPathComponent(formatter.string(from: now))
        } else { directory = root.appendingPathComponent("2026/01/01") }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(UUID().uuidString + ".jsonl")
        var metadata: [String: Any] = ["id": UUID().uuidString, "source": source, "originator": originator]
        if let threadSource { metadata["thread_source"] = threadSource }
        try line("session_meta", metadata).write(to: url)
        return url
    }
    private func append(_ data: Data, to url: URL) throws {
        let handle = try FileHandle(forWritingTo: url); defer { try? handle.close() }
        try handle.seekToEnd(); try handle.write(contentsOf: data)
    }
    private func event(_ kind: String, turn: String, at date: Date? = nil) throws -> Data {
        try line("event_msg", ["type": kind, "turn_id": turn, "last_agent_message": "PRIVATE BODY MUST NOT BE RETURNED"], at: date)
    }
    func testWorkDesktopRecognizesLocalUserAndExplicitDesktopThreadsOnly() throws {
        let modern = try session(originator: "codex_work_desktop", threadSource: "user")
        let created = try session(originator: "codex_work_desktop", threadSource: "agent_created_thread")
        let classic = try session(threadSource: "user")
        let ignored = try [
            session(originator: "codex_work_desktop", threadSource: "automation"),
            session(originator: "codex_work_desktop", threadSource: "guardian_review"),
            session(originator: "codex_work_desktop", threadSource: "subagent"),
            session(source: ["subagent": [:]], originator: "codex_work_desktop"),
            session(source: "cli", originator: "codex_work_desktop"),
            session(originator: "codex_work_desktop_fake", threadSource: "user"),
            session(originator: "Codex Desktop", threadSource: "automation")
        ]
        var reader = CodexJournalReader(root: root)
        XCTAssertTrue(reader.start(at: now))
        let turns = [UUID().uuidString, UUID().uuidString, UUID().uuidString]
        for (file, turn) in zip([modern, created, classic], turns) {
            try append(event("task_complete", turn: turn), to: file)
        }
        for file in ignored { try append(event("task_complete", turn: UUID().uuidString), to: file) }
        XCTAssertEqual(Set(reader.poll(now: now).map(\.turnID)), Set(turns))
        XCTAssertTrue(reader.poll(now: now).isEmpty)
    }

    func testDayFallbackRespectsDSTMidnightAndTimeZoneChanges() throws {
        var reader = CodexJournalReader(root: root)
        let pacific = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let utc = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        // The last half-hour of a 25-hour day. Subtracting 86,400 seconds
        // would still give November 1 locally and miss October 31.
        let late = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-02T07:30:00Z"))
        let midnight = late.addingTimeInterval(1800)
        let oct31 = root.appendingPathComponent("2026/10/31")
        let nov1 = root.appendingPathComponent("2026/11/01")
        let nov2 = root.appendingPathComponent("2026/11/02")
        XCTAssertEqual(reader.sessionDays(at: late, local: pacific), [oct31, nov1, nov2])
        XCTAssertEqual(reader.sessionDays(at: late, local: utc), [nov1, nov2])
        XCTAssertEqual(reader.sessionDays(at: late, local: pacific), [oct31, nov1, nov2])
        XCTAssertEqual(reader.sessionDays(at: midnight, local: pacific), [nov1, nov2])
        XCTAssertEqual(reader.sessionDays(at: late, local: pacific), [oct31, nov1, nov2])
    }
    func testRemovingStandbyFilesDoesNotSkipTheNextPendingCompletion() throws {
        var sessions: [URL] = []
        for index in 0..<74 {
            let url = try session(inDay: false)
            try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(Double(index - 100))],
                                                  ofItemAtPath: url.path)
            sessions.append(url)
        }
        var reader = CodexJournalReader(root: root)
        XCTAssertTrue(reader.start(at: now))
        XCTAssertTrue(reader.poll(now: now).isEmpty)
        for file in sessions[1..<10] { try FileManager.default.removeItem(at: file) }
        let turn = UUID().uuidString
        try append(event("task_complete", turn: turn), to: sessions[0])
        XCTAssertEqual(reader.poll(now: now).map(\.turnID), [turn])
        XCTAssertTrue(reader.poll(now: now).isEmpty)
    }
    func testStartupNeverReplaysHistoryButOldDateActiveChatCanFinish() throws {
        let url = try session(inDay: false), old = UUID().uuidString, fresh = UUID().uuidString
        try append(event("task_complete", turn: old), to: url)
        var reader = CodexJournalReader(root: root); XCTAssertTrue(reader.start(at: now))
        XCTAssertTrue(reader.poll(now: now).isEmpty)
        try append(event("task_complete", turn: fresh, at: now.addingTimeInterval(1)), to: url)
        XCTAssertEqual(reader.poll(now: now.addingTimeInterval(2)).map(\.turnID), [fresh])
    }
    func testReopenedOldChatOutsideActiveCursorsSkipsHistoryAndDeliversEachTurnOnce() throws {
        var sessions: [URL] = []
        for index in 0..<65 {
            let url = try session(inDay: false)
            try append(event("task_complete", turn: UUID().uuidString), to: url)
            try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(Double(index - 100))],
                                                  ofItemAtPath: url.path)
            sessions.append(url)
        }
        var reader = CodexJournalReader(root: root)
        XCTAssertTrue(reader.start(at: now))
        XCTAssertTrue(reader.poll(now: now).isEmpty)
        let first = UUID().uuidString, last = UUID().uuidString
        try append(event("task_complete", turn: first, at: now.addingTimeInterval(1)), to: sessions[0])
        try append(event("task_complete", turn: last, at: now.addingTimeInterval(2)), to: sessions[64])
        XCTAssertEqual(reader.poll(now: now.addingTimeInterval(3)).map(\.turnID), [first, last])
        XCTAssertTrue(reader.poll(now: now.addingTimeInterval(4)).isEmpty)

        let next = UUID().uuidString
        try append(event("task_complete", turn: next, at: now.addingTimeInterval(5)), to: sessions[1])
        XCTAssertEqual(reader.poll(now: now.addingTimeInterval(6)).map(\.turnID), [next])
        XCTAssertTrue(reader.poll(now: now.addingTimeInterval(7)).isEmpty)
    }
    func testNewShortTaskBetweenPollsStillCompletes() throws {
        var reader = CodexJournalReader(root: root); XCTAssertTrue(reader.start(at: now))
        let url = try session(), turn = UUID().uuidString
        try append(event("task_started", turn: turn), to: url); try append(event("task_complete", turn: turn), to: url)
        XCTAssertEqual(reader.poll(now: now).map(\.kind), [.started, .completed])
    }
    func testFileHintsDiscoverAColdPathAndStillValidateSourceAndDeduplicate() throws {
        var reader = CodexJournalReader(root: root)
        XCTAssertTrue(reader.start(at: now))
        let old = try session(inDay: false)
        let cli = try session(source: "cli", inDay: false)
        let turn = UUID().uuidString
        try append(event("task_complete", turn: UUID().uuidString, at: now.addingTimeInterval(-1)), to: old)
        try append(event("task_complete", turn: turn), to: old)
        try append(event("task_complete", turn: UUID().uuidString), to: cli)
        XCTAssertEqual(reader.poll(now: now, changed: [old, cli]).map(\.turnID), [turn])
        XCTAssertTrue(reader.poll(now: now, changed: [old, cli]).isEmpty)
    }
    func testCLIAndSubagentsCannotRingDesktopCompletion() throws {
        let cli = try session(source: "cli"), child = try session(source: ["subagent": ["thread_spawn": [:]]]), other = try session(originator: "other")
        var reader = CodexJournalReader(root: root); XCTAssertTrue(reader.start(at: now))
        for url in [cli, child, other] { try append(event("task_complete", turn: UUID().uuidString), to: url) }
        XCTAssertTrue(reader.poll(now: now).isEmpty)
    }
    func testFourRepeatedTasksAndDuplicateRecordsPlayOnceEach() throws {
        let url = try session(); var reader = CodexJournalReader(root: root); XCTAssertTrue(reader.start(at: now))
        for _ in 0..<4 {
            let turn = UUID().uuidString
            try append(event("task_started", turn: turn), to: url)
            try append(event("task_complete", turn: turn), to: url)
            try append(event("task_complete", turn: turn), to: url)
            XCTAssertEqual(reader.poll(now: now).map(\.kind), [.started, .completed])
            XCTAssertTrue(reader.poll(now: now).isEmpty)
        }
    }
    func testSimultaneousWindowsRemainIndependent() throws {
        let first = try session(), second = try session()
        var reader = CodexJournalReader(root: root); XCTAssertTrue(reader.start(at: now))
        let a = UUID().uuidString, b = UUID().uuidString
        try append(event("task_complete", turn: a), to: first); try append(event("task_complete", turn: b), to: second)
        XCTAssertEqual(Set(reader.poll(now: now).map(\.turnID)), [a,b])
    }
    func testPartialRecordWaitsForNewlineAndStopDiscardsIt() throws {
        let url = try session(); var reader = CodexJournalReader(root: root); XCTAssertTrue(reader.start(at: now))
        let data = try event("task_complete", turn: UUID().uuidString), split = data.count / 2
        try append(data.prefix(split), to: url); XCTAssertTrue(reader.poll(now: now).isEmpty)
        try append(data.suffix(data.count-split), to: url); XCTAssertEqual(reader.poll(now: now).map(\.kind), [.completed])
        reader.stop(); try append(event("task_complete", turn: UUID().uuidString), to: url)
        XCTAssertTrue(reader.poll(now: now).isEmpty)
    }
    func testNewPartialSessionHeaderRetriesWithoutDirectoryChange() throws {
        var reader = CodexJournalReader(root: root); XCTAssertTrue(reader.start(at: now))
        let url = try session(), header = try Data(contentsOf: url), split = header.count / 2
        try header.prefix(split).write(to: url)
        XCTAssertTrue(reader.poll(now: now).isEmpty)
        try append(header.suffix(header.count-split), to: url)
        try append(event("task_complete", turn: UUID().uuidString), to: url)
        XCTAssertEqual(reader.poll(now: now).map(\.kind), [.completed])
    }
    func testReplacementRevalidatesSessionSourceBeforeReadingEvents() throws {
        let url = try session(); var reader = CodexJournalReader(root: root); XCTAssertTrue(reader.start(at: now))
        let child = try session(source: ["subagent": ["thread_spawn": [:]]])
        try FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: child, to: url)
        try append(event("task_complete", turn: UUID().uuidString), to: url)
        XCTAssertTrue(reader.poll(now: now).isEmpty)
        XCTAssertTrue(reader.poll(now: now).isEmpty)
    }
    func testMalformedQuotedAndNonterminalEventsCannotComplete() throws {
        let url = try session(); var reader = CodexJournalReader(root: root); XCTAssertTrue(reader.start(at: now))
        try append(Data("broken JSON\n".utf8), to: url)
        try append(line("response_item", ["type": "message", "text": "task_complete", "turn_id": UUID().uuidString]), to: url)
        try append(event("agent_message", turn: UUID().uuidString), to: url)
        XCTAssertTrue(reader.poll(now: now).isEmpty)
    }
    func testOversizedRecordDoesNotBlockFollowingCompletion() throws {
        let url = try session(); var reader = CodexJournalReader(root: root); XCTAssertTrue(reader.start(at: now))
        var oversized = Data(repeating: 65, count: 1_100_000); oversized.append(10)
        try append(oversized, to: url); try append(event("task_complete", turn: UUID().uuidString), to: url)
        XCTAssertEqual(reader.poll(now: now).map(\.kind), [.completed])
    }
    func testStaleAndFutureCopiedEventsAreIgnoredAndAbortIsNotCompletion() throws {
        let url = try session(); var reader = CodexJournalReader(root: root); XCTAssertTrue(reader.start(at: now))
        try append(event("task_complete", turn: UUID().uuidString, at: now.addingTimeInterval(-1)), to: url)
        try append(event("task_complete", turn: UUID().uuidString, at: now.addingTimeInterval(100)), to: url)
        try append(event("turn_aborted", turn: UUID().uuidString), to: url)
        XCTAssertEqual(reader.poll(now: now).map(\.kind), [.aborted])
    }
    func testExpiredCompletionCanReleaseActivityButCannotNotifyAfterWake() throws {
        let url = try session(); var reader = CodexJournalReader(root: root); XCTAssertTrue(reader.start(at: now))
        try append(event("task_complete", turn: UUID().uuidString, at: now.addingTimeInterval(1)), to: url)
        let event = try XCTUnwrap(reader.poll(now: now.addingTimeInterval(700)).first)
        XCTAssertEqual(event.kind, .completed)
        XCTAssertFalse(event.isFresh(at: now.addingTimeInterval(700)))
        XCTAssertFalse(event.isFresh(at: now))
        XCTAssertTrue(event.isFresh(at: now.addingTimeInterval(601)))
    }
}
