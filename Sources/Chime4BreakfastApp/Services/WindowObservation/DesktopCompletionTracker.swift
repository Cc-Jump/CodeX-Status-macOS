import Foundation

/// Recent desktop clients can show a local work response in a window even
/// when no corresponding journal is available. Use only the same request's
/// Stop -> new action strip transition. An old page cannot arm this path.
struct DesktopCompletionTracker {
    struct Result {
        let started: Date
        let ended: Date
        let away: Bool
    }

    private struct Active {
        var request: UInt
        let started: Date
        var awaitingAnswer = false
        var away: Bool
        var idleSince: Date?
        var candidate: UInt?
        var candidateSince: Date?
    }
    private var active: [String: Active] = [:]
    var isActive: Bool { !active.isEmpty }
    var confirming: Set<String> { Set(active.compactMap { $0.value.candidate == nil ? nil : $0.key }) }

    mutating func noteAway() {
        for key in active.keys { active[key]?.away = true }
    }

    mutating func retainWindows(_ windows: Set<String>) {
        active = active.filter { windows.contains($0.key) }
    }

    mutating func observe(_ window: String, turn: DesktopControls.Turn?, generating: Bool,
                          away: Bool, now: Date, attention: Bool = false) -> Result? {
        guard let turn else {
            if !attention { active[window] = nil }
            return nil
        }
        var state = active[window]
        if let previous = state, previous.request != turn.request {
            if previous.request == turn.previousUnanswered, previous.idleSince == nil,
               previous.awaitingAnswer || generating {
                // Preserve the original start, so a long wait for the user
                // cannot turn one journal + desktop completion into two.
                state?.request = turn.request
                state?.awaitingAnswer = false
            } else {
                state = nil
            }
            active[window] = state
        }
        if generating || attention {
            if state != nil || (generating && turn.response == nil) {
                active[window] = Active(request: turn.request, started: state?.started ?? now,
                                        awaitingAnswer: attention, away: away || state?.away == true)
            }
            return nil
        }
        guard var state else { return nil }
        state.away = state.away || away
        // Expiration can only discard an interrupted turn. It never emits.
        if let since = state.idleSince, now.timeIntervalSince(since) > 10 {
            active[window] = nil
            return nil
        }
        if state.idleSince == nil { state.idleSince = now }
        if let response = turn.response, response == state.candidate, let first = state.candidateSince {
            guard now.timeIntervalSince(first) >= 0.25 else { active[window] = state; return nil }
            active[window] = nil
            return Result(started: state.started, ended: first, away: state.away)
        }
        state.candidate = turn.response
        state.candidateSince = turn.response == nil ? nil : now
        active[window] = state
        return nil
    }
}

/// Pair corresponding reports without a global cooldown. Two local turns,
/// or two different windows, must still be allowed to finish at once.
struct CompletionPairing {
    enum Source { case journal, window }
    private struct Receipt {
        let source: Source
        let started: Date?
        let ended: Date
    }
    private var unmatched: [Receipt] = []
    mutating func admit(_ source: Source, started: Date?, ended: Date) -> Bool {
        unmatched.removeAll { ended.timeIntervalSince($0.ended) > 12 }
        let match = unmatched.indices.filter { index in
            let receipt = unmatched[index]
            guard receipt.source != source, abs(receipt.ended.timeIntervalSince(ended)) <= 3 else { return false }
            guard let a = receipt.started, let b = started else { return true }
            return abs(a.timeIntervalSince(b)) <= 3
        }.min { abs(unmatched[$0].ended.timeIntervalSince(ended)) < abs(unmatched[$1].ended.timeIntervalSince(ended)) }
        if let match {
            unmatched.remove(at: match)
            return false
        }
        if unmatched.count >= 64 { unmatched.removeFirst() }
        unmatched.append(Receipt(source: source, started: started, ended: ended))
        return true
    }
}
