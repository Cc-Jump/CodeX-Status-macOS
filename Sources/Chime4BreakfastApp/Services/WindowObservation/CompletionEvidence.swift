import Foundation

/// Positive UI evidence, independent of a transiently missing Stop control.
enum CompletionEvidence {
    static func conversationID(from document: String) -> String? {
        guard let url = URL(string: document), ["app", "codex", "https", "http"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        // Electron's AXWebArea URL follows the selected conversation route.
        return document.range(of: #"(?i)[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}"#, options: .regularExpression)
            .map { String(document[$0]).lowercased() }
    }

    static func isTerminalLabel(_ text: String, app: TargetApp) -> Bool {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // The installed renderer describes this action as being beneath a
        // completed assistant response. Real short replies expose it without
        // any Worked for divider. That divider describes elapsed activity and
        // can precede the final answer, so it is not completion evidence.
        // AXWindowScan accepts these labels only on actual AXButtons, never
        // transcript prose or a generic code/message Copy control.
        return ["Rate response", "评价回复"].contains(value)
    }

    static func tokens(from labels: [String]) -> Set<String> {
        var occurrences: [String: Int] = [:]
        return Set(labels.map { label in
            occurrences[label, default: 0] += 1
            return label + "#" + String(occurrences[label]!)
        })
    }
}
