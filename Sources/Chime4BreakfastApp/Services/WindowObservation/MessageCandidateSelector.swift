import Foundation

struct MessageCandidateSelector {
    enum Confidence: Equatable { case low, high }
    struct Candidate: Equatable { let message: String; let confidence: Confidence }
    private enum Speaker {
        case assistant
        case user
        case unknown
    }

    private let blockedPhrases = [
        "search",
        "new chat",
        "settings",
        "continue",
        "open",
        "share",
        "history",
        "projects",
        "use cmd + i to generate code",
        "command k",
        "chatgpt",
        "codex",
        "send",
        "stop",
        "stop response",
        "regenerate",
        "retry",
        "copy",
        "edit",
        "you",
        "how can i help",
        "good response",
        "bad response"
    ]

    func select(from rawStrings: [String]) -> String? {
        selectCandidate(from: rawStrings)?.message
    }

    func selectCandidate(from rawStrings: [String]) -> Candidate? {
        let cleaned = rawStrings
            .map { $0.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .reduce(into: [String]()) { result, next in
                if result.last != next {
                    result.append(next)
                }
            }

        var currentSpeaker = Speaker.unknown
        var candidates: [(offset: Int, text: String, speaker: Speaker)] = []

        for (offset, text) in cleaned.enumerated() {
            if let speaker = speakerLabel(for: text) {
                currentSpeaker = speaker
                continue
            }

            if isActionLabel(text) {
                continue
            }

            guard isLikelyConversationText(text) || (currentSpeaker == .assistant && text.count >= 2 && !isBlocked(text)) else { continue }
            candidates.append((offset: offset, text: text, speaker: currentSpeaker))
        }

        let assistantCandidates = candidates.filter { $0.speaker == .assistant }
        if let latestAssistant = assistantCandidates.last {
            return Candidate(message: latestAssistant.text, confidence: .high)
        }

        let qualifying = candidates.map { (offset: $0.offset, element: $0.text) }
        guard !qualifying.isEmpty else { return nil }

        let midpoint = cleaned.count / 2
        let recent = qualifying.filter { $0.offset >= midpoint }
        let pool = recent.isEmpty ? qualifying : recent

        guard let selected = pool.max(by: { score(for: $0.element, index: $0.offset, total: cleaned.count) < score(for: $1.element, index: $1.offset, total: cleaned.count) }) else { return nil }
        return Candidate(message: selected.element, confidence: .low)
    }

    /// A change-detection key built from the tail of the transcript. Unlike the
    /// single selected message (which can stay stuck on an older, longer reply
    /// when new answers are short), the tail always changes when a new reply
    /// appears, so fingerprints derived from it reliably distinguish
    /// consecutive completions.
    func tailKey(from rawStrings: [String]) -> String? {
        let cleaned = rawStrings
            .map { $0.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .reduce(into: [String]()) { result, next in
                if result.last != next {
                    result.append(next)
                }
            }

        let qualifying = cleaned.filter { isLikelyConversationText($0) }
        guard !qualifying.isEmpty else { return nil }

        return qualifying.suffix(8).joined(separator: "\u{241E}")
    }

    private func speakerLabel(for text: String) -> Speaker? {
        switch text.lowercased() {
        case "you", "user", "你", "用户":
            return .user
        case "assistant", "codex", "chatgpt", "助手", "助理":
            return .assistant
        default:
            return nil
        }
    }

    private func isActionLabel(_ text: String) -> Bool {
        let lowered = text.lowercased()
        return [
            "复制", "编辑", "重试", "重新生成", "赞", "踩",
            "copy",
            "edit",
            "good response",
            "bad response",
            "retry",
            "regenerate"
        ].contains(lowered)
    }

    private func isBlocked(_ text: String) -> Bool {
        let lowered = text.lowercased()
        return AXScan.isGeneratingString(text) || ["新建聊天", "新任务", "搜索", "设置", "项目", "历史记录", "发送", "继续", "打开", "分享", "复制", "编辑"].contains(text)
            || blockedPhrases.contains { lowered == $0 || lowered.hasPrefix($0 + " ") }
    }

    private func isLikelyConversationText(_ text: String) -> Bool {
        let words = text.split(separator: " ")

        let hanCount = text.unicodeScalars.filter { (0x3400...0x9FFF).contains($0.value) }.count
        if (words.count < 3 || text.count < 18) && hanCount < 5 {
            return false
        }

        if isBlocked(text) {
            return false
        }

        return true
    }

    private func score(for text: String, index: Int, total: Int) -> Double {
        let lowered = text.lowercased()
        let words = text.split(separator: " ").count
        let recency = Double(index + 1) / Double(max(total, 1))
        let punctuationBonus = lowered.contains(".") || lowered.contains("?") || lowered.contains("!") || lowered.contains(":") ? 14.0 : 0.0
        let sentenceBonus = words >= 8 ? 10.0 : Double(words)
        let lengthBonus = min(Double(text.count), 140.0) * 0.14
        let markdownBonus = lowered.contains("```") || lowered.contains("`") ? 6.0 : 0.0
        let recencyBonus = recency * 24.0

        return punctuationBonus + sentenceBonus + lengthBonus + markdownBonus + recencyBonus
    }
}
