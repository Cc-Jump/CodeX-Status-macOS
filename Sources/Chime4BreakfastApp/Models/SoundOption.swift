import Foundation

struct SoundOption: Identifiable, Codable, Equatable {
    let id: String
    let title: String
    let filename: String

    static let catalog: [SoundOption] = [
        // Keep the approved custom ID so an existing valid selection survives.
        .init(id: "breath-air", title: L10n.text("Clear tone"), filename: "chime-breath-air-cue.wav"),
        .init(id: "starlit-drop", title: L10n.text("Starlit drop"), filename: "chime-starlit-drop.wav"),
        .init(id: "moon-arc", title: L10n.text("Moon arc"), filename: "chime-moon-arc.wav"),
        .init(id: "distant-shore", title: L10n.text("Distant shore"), filename: "chime-distant-shore.wav"),
        .init(id: "crystal-attention", title: L10n.text("Crystal · attention"), filename: "chime-crystal-attention.wav"),
        .init(id: "gravity-attention", title: L10n.text("Gravity · attention"), filename: "chime-gravity-attention.wav")
    ]

    private static let attentionIDs: Set<String> = ["crystal-attention", "gravity-attention"]
    static var completionCatalog: [SoundOption] { catalog.filter { !attentionIDs.contains($0.id) } }

    static func options(for eventType: NotificationEventType) -> [SoundOption] {
        eventType == .attention ? catalog.filter { attentionIDs.contains($0.id) } : completionCatalog
    }

    static func attentionID(_ id: String) -> String {
        attentionIDs.contains(id) ? id : defaultAttentionID
    }

    static func completionID(_ id: String) -> String {
        completionCatalog.contains { $0.id == id } ? id : defaultCompletionID
    }

    static func option(for id: String) -> SoundOption? {
        catalog.first(where: { $0.id == id })
    }

    static let defaultCompletionID = "breath-air"
    static let defaultAttentionID = "crystal-attention"

    static func repairedID(_ id: String, fallback: String) -> String {
        option(for: id) == nil ? fallback : id
    }
}
