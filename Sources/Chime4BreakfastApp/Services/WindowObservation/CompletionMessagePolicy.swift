import Foundation

/// Extract text only. Empty-reply fallback belongs after positive terminal
/// evidence in FinishEdgeDetector, never after Stop merely disappears.
enum CompletionMessagePolicy {
    static func message(candidate: String?, wasActive: Bool, generating: Bool?, complete: Bool) -> String? {
        guard wasActive, generating == false, complete else { return nil }
        return candidate
    }
}
