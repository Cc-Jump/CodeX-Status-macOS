import Foundation

enum TargetApp: String, Codable, CaseIterable, Identifiable, Hashable {
    case codex

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .codex:
            "Codex"
        }
    }

    var bundleIdentifier: String {
        switch self {
        case .codex:
            "com.openai.codex"
        }
    }
}
