import Combine
import Foundation
import OSLog

@MainActor
final class QuotaStore: ObservableObject {
    @Published private(set) var reading: QuotaReading?
    @Published private(set) var isLoading = false
    @Published private(set) var failure: CodexQuotaError?
    var error: String? { failure?.localizedDescription }
    private static let refreshInterval: TimeInterval = 60
    private static let firstRetryDelay: TimeInterval = 10

    private var automaticRefresh = false
    private var retryDelay = firstRetryDelay
    private var refreshTimer: Timer?
    private var expiryTimer: Timer?
    private let read: @Sendable () throws -> Data
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "io.github.cc-jump.codex-status", category: "Quota")

    init(read: @escaping @Sendable () throws -> Data = CodexQuotaClient.read) {
        self.read = read
    }

    func start() {
        guard !automaticRefresh else { return }
        automaticRefresh = true
        refresh()
    }

    func refresh() {
        guard !isLoading else { return }
        refreshTimer?.invalidate()
        isLoading = true
        let read = self.read
        Task { [weak self] in
            let result = await Task.detached(priority: .utility) { Result { try QuotaReading.parse(read()) } }.value
            self?.finishRefresh(result)
        }
    }

    private func finishRefresh(_ result: Result<QuotaReading, Error>) {
        let now = Date()
        var delay = Self.refreshInterval
        switch result {
        case .success(let latest) where latest.isCurrent(at: now) && latest.remaining != nil:
            updateReading(latest, now: now)
            failure = nil
            retryDelay = Self.firstRetryDelay
            logger.info("Read succeeded remainingKnown=true cardsKnown=\(latest.resetCredits != nil, privacy: .public)")
        case .success(let latest):
            if reading?.icon(at: now).remaining == nil {
                updateReading(latest, now: now)
            }
            failure = .unavailable
            delay = nextRetryDelay()
            logger.info("Read returned no current quota")
        case .failure(let failure):
            // A failed request does not undo the last confirmed snapshot.
            // The existing expiry timer still hides its values at the boundary.
            self.failure = failure as? CodexQuotaError ?? .unavailable
            delay = nextRetryDelay()
            if case .timedOut? = failure as? CodexQuotaError {
                logger.info("Read timed out")
            } else {
                logger.info("Read unavailable")
            }
        }
        isLoading = false
        if automaticRefresh {
            refreshTimer = schedule(at: now.addingTimeInterval(delay), action: { $0.refresh() })
        }
    }

    private func updateReading(_ latest: QuotaReading, now: Date) {
        reading = latest
        expiryTimer?.invalidate()
        guard latest.isCurrent(at: now) else { return }
        expiryTimer = schedule(at: latest.validUntil) { store in
            store.objectWillChange.send()
            if store.automaticRefresh { store.refresh() }
        }
    }

    private func nextRetryDelay() -> TimeInterval {
        let delay = retryDelay
        retryDelay = min(delay * 2, Self.refreshInterval)
        return delay
    }

    private func schedule(at date: Date, action: @MainActor @escaping (QuotaStore) -> Void) -> Timer {
        let timer = Timer(fire: date, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                if let self { action(self) }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

    var icon: IdleQuotaValue { reading?.icon(at: Date()) ?? IdleQuotaValue(remaining: nil, resetCredits: nil) }
    var remainingText: String { icon.remainingText }
    var resetText: String { icon.resetText }
    var nextResetText: String {
        guard let date = reading?.nextReset(at: Date()) else { return L10n.text("Not provided") }
        return Self.formatResetDate(date)
    }

    private static let resetFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = L10n.locale
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.setLocalizedDateFormatFromTemplate("MMMdHHmm")
        return formatter
    }()

    static func formatResetDate(_ date: Date, timeZone: TimeZone = .current) -> String {
        if resetFormatter.timeZone != timeZone { resetFormatter.timeZone = timeZone }
        return resetFormatter.string(from: date)
    }

    isolated deinit { refreshTimer?.invalidate(); expiryTimer?.invalidate() }
}

extension IdleQuotaValue {
    var remainingText: String { remaining == nil ? "—" : numberText + "%" }
    var resetText: String { resetCredits.map { L10n.format("%@ cards", String($0)) } ?? L10n.text("Not provided") }
    var summary: String { L10n.format("Codex remaining: %@, reset cards: %@", remainingText, resetText) }
}
