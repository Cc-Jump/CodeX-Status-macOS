import XCTest
@testable import Chime4BreakfastApp

@MainActor
final class QuotaStoreTests: XCTestCase {
    func testInterruptedRefreshKeepsCurrentQuotaUntilRecovery() async throws {
        let replies = QuotaFixtureReplies([
            .success(fixture(used: 40)),
            .failure(.unavailable),
            .success(Data(#"{"rateLimits":{"primary":null}}"#.utf8)),
            .success(fixture(used: 100))
        ])
        let store = QuotaStore(read: { try replies.read() })

        store.refresh()
        try await waitUntil { !store.isLoading }
        let original = try XCTUnwrap(store.reading)
        XCTAssertEqual(store.icon.remaining, 60)

        store.refresh()
        try await waitUntil { !store.isLoading }
        XCTAssertEqual(store.reading, original)
        XCTAssertEqual(store.icon.remaining, 60)

        store.refresh()
        try await waitUntil { !store.isLoading }
        XCTAssertEqual(store.icon.remaining, 60)

        store.refresh()
        try await waitUntil { !store.isLoading }
        XCTAssertEqual(store.icon.remaining, 0)
        XCTAssertNil(store.error)
    }

    func testResetExpiryRefreshesAutomatically() async throws {
        let reset = Date().addingTimeInterval(1.5).timeIntervalSince1970
        let replies = QuotaFixtureReplies([
            .success(fixture(used: 40, reset: reset)),
            .success(fixture(used: 10))
        ])
        let store = QuotaStore(read: { try replies.read() })

        store.start()
        try await waitUntil { store.icon.remaining == 60 }
        try await waitUntil { store.icon.remaining == 90 }
        XCTAssertEqual(replies.remainingCount, 0)
    }

    func testUnavailableStartupRetriesAutomatically() async throws {
        let replies = QuotaFixtureReplies([.failure(.unavailable), .success(fixture(used: 10))])
        let store = QuotaStore(read: { try replies.read() })

        store.start()
        try await waitUntil { store.error != nil }
        XCTAssertNil(store.icon.remaining)
        try await waitUntil(timeout: .seconds(15)) { store.icon.remaining == 90 }
        XCTAssertNil(store.error)
    }

    func testReadDeadlineWhenHelperKeepsStdoutOpen() throws {
        let script = try quotaHelper("""
        trap '' TERM
        while IFS= read -r line; do :; done
        """)
        let start = ContinuousClock.now

        XCTAssertThrowsError(try CodexQuotaClient.read(executable: script.path, timeout: 0.25)) {
            guard case .timedOut? = $0 as? CodexQuotaError else { return XCTFail("Expected a read timeout") }
        }
        XCTAssertLessThan(start.duration(to: .now), .seconds(2))
    }

    func testQuotaHelperAcceptsOnlyThePendingResponse() throws {
        let script = try quotaHelper("""
        read -r initialize
        echo '{"id":1,"result":{"rateLimits":{"primary":{"usedPercent":98}}}}'
        echo '{"id":0,"result":{}}'
        read -r initialized
        read -r readQuota
        echo '{"id":0,"error":{"code":-1}}'
        echo '{"id":1,"method":"server/request","params":{}}'
        echo '{"id":true,"result":{"rateLimits":{"primary":{"usedPercent":99}}}}'
        echo '{"id":1,"result":{"rateLimits":{"primary":{"usedPercent":21}}}}'
        """)
        let response = try CodexQuotaClient.read(executable: script.path, timeout: 2)
        let reading = try QuotaReading.parse(response)
        XCTAssertEqual(reading.remaining, 79)
    }

    func testHelperExitingDuringHandshakeDoesNotTerminateApp() throws {
        let script = try quotaHelper("""
        read -r initialize
        exec 0<&-
        echo '{"id":0,"result":{}}'
        """)
        XCTAssertThrowsError(try CodexQuotaClient.read(executable: script.path, timeout: 2))
    }

    func testQuotaDiscoveryDoesNotRunAnExecutableFromRelativePath() throws {
        let options = CodexQuotaClient.executablePaths(environmentPath: ".:relative:/usr/bin:/tools")
        XCTAssertTrue(options.allSatisfy { $0.hasPrefix("/") })
        XCTAssertTrue(options.contains("/tools/codex"))
    }

    func testSimultaneousRefreshIsCoalescedAndMissingClientCanRecover() async throws {
        let replies = QuotaFixtureReplies([.failure(.missingCLI), .success(fixture(used: 32))])
        let store = QuotaStore(read: { try replies.read() })
        for _ in 0..<40 { store.refresh() }
        try await waitUntil { !store.isLoading }
        XCTAssertEqual(store.failure, .missingCLI)
        XCTAssertEqual(replies.remainingCount, 1)
        XCTAssertNil(store.icon.remaining)
        store.refresh()
        try await waitUntil { !store.isLoading }
        XCTAssertEqual(store.icon.remaining, 68)
        XCTAssertNil(store.failure)
    }

    private func quotaHelper(_ body: String) throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let script = directory.appending(path: "quota-helper")
        try "#!/bin/sh\n\(body)\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        return script
    }

    private func fixture(used: Int, reset: TimeInterval? = nil) -> Data {
        let timestamp = reset.map { ",\"resetsAt\":\($0)" } ?? ""
        return Data("{\"rateLimits\":{\"primary\":{\"usedPercent\":\(used)\(timestamp)}}}".utf8)
    }

    private func waitUntil(timeout: Duration = .seconds(4), _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while !condition(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(condition(), "The quota did not reach the expected state")
    }
}

private final class QuotaFixtureReplies: @unchecked Sendable {
    private let lock = NSLock()
    private var replies: [Result<Data, CodexQuotaError>]

    init(_ replies: [Result<Data, CodexQuotaError>]) {
        self.replies = replies
    }

    var remainingCount: Int {
        lock.withLock { replies.count }
    }

    func read() throws -> Data {
        try lock.withLock {
            guard !replies.isEmpty else { throw CodexQuotaError.unavailable }
            return try replies.removeFirst().get()
        }
    }
}
