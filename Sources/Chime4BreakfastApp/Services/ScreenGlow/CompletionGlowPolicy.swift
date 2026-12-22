import Foundation

/// Presentation lifetime only. Detection, sounds and user preferences stay
/// outside this bounded state machine; no conversation or event queue lives here.
struct CompletionGlowPolicy {
    enum Phase: Equatable { case idle, initial, sustained, fading, suspended }
    enum Action: Equatable { case none, initial, sustain, fade, release }
    private(set) var phase: Phase = .idle
    private var deadline: TimeInterval = 0
    private var activityDuringInitial = false

    mutating func complete(at now: TimeInterval, blocked: Bool) -> Action {
        if blocked { phase = .suspended; return .none }
        guard phase == .idle || phase == .fading else { return .none }
        phase = .initial
        deadline = now + MistBreath.duration
        activityDuringInitial = false
        return .initial
    }

    mutating func activity(at now: TimeInterval) -> Action {
        if phase == .initial { activityDuringInitial = true; return .none }
        guard phase == .sustained else { return .none }
        phase = .fading; deadline = now + MistBreath.fadeDuration
        return .fade
    }

    mutating func tick(at now: TimeInterval) -> Action {
        if phase == .initial && now >= deadline {
            if activityDuringInitial {
                phase = .fading; deadline = now + MistBreath.fadeDuration
                return .fade
            }
            phase = .sustained; return .sustain
        }
        if phase == .fading && now >= deadline { phase = .idle; return .release }
        return .none
    }

    mutating func suspend() -> Action {
        guard phase != .idle else { return .none }
        // Activity already acknowledged a fading cue: never resurrect it.
        phase = phase == .fading ? .idle : .suspended
        return .release
    }

    mutating func resume(isFresh: Bool) -> Action {
        guard phase == .suspended else { return .none }
        phase = isFresh ? .sustained : .idle
        return isFresh ? .sustain : .release
    }
}
