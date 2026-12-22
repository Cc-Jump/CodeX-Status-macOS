import Foundation

@MainActor
final class PreferencesStore: ObservableObject {
    @Published var preferences: UserPreferences {
        didSet {
            persist()
        }
    }

    private let defaults: UserDefaults
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private let storageKey = "user-preferences"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let restored = defaults.data(forKey: storageKey).flatMap { try? JSONDecoder().decode(UserPreferences.self, from: $0) } ?? .defaultValue
        self.preferences = restored
        // Persist repaired sound references and remove obsolete target fields.
        // Keep all supported preferences and the unrelated defaults domain.
        persist()
    }

    private func persist() {
        guard let data = try? encoder.encode(preferences) else { return }
        defaults.set(data, forKey: storageKey)
    }
}
