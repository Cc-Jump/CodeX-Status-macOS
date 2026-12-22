import Foundation

enum QuietHoursMode: String, Codable, CaseIterable, Equatable {
    case allSignals
    case soundOnly

    var title: String {
        switch self {
        case .allSignals:
            L10n.text("Mute all alerts")
        case .soundOnly:
            L10n.text("Mute sound only")
        }
    }
}

enum SoundRoutingMode: String, Codable, CaseIterable, Equatable {
    case event
    case app

    var title: String {
        switch self {
        case .event:
            L10n.text("Per event")
        case .app:
            L10n.text("Per app")
        }
    }
}

struct UserPreferences: Codable, Equatable {
    var watchCodex: Bool
    var completionAlertsEnabled: Bool
    var attentionAlertsEnabled: Bool
    var completionSoundID: String
    var attentionSoundID: String
    var soundRoutingMode: SoundRoutingMode = .event
    var codexSoundID: String = SoundOption.defaultCompletionID
    var quietHoursEnabled: Bool
    var quietHoursStartHour: Int
    var quietHoursEndHour: Int
    var quietHoursMode: QuietHoursMode = .allSignals
    var screenGlowEnabled: Bool
    var notificationsEnabled: Bool = false
    var customAttentionPhrases: [String] = []
    var glowIntensity: Double = 1.0

    static let defaultValue = UserPreferences(
        watchCodex: true,
        completionAlertsEnabled: true,
        attentionAlertsEnabled: true,
        completionSoundID: SoundOption.defaultCompletionID,
        attentionSoundID: SoundOption.defaultAttentionID,
        soundRoutingMode: .event,
        codexSoundID: SoundOption.defaultCompletionID,
        quietHoursEnabled: false,
        quietHoursStartHour: 22,
        quietHoursEndHour: 8,
        quietHoursMode: .allSignals,
        screenGlowEnabled: true,
        notificationsEnabled: false,
        customAttentionPhrases: [],
        glowIntensity: 1.0
    )

    func isWatching(_ app: TargetApp) -> Bool {
        switch app {
        case .codex:
            watchCodex
        }
    }

    mutating func setWatching(_ app: TargetApp, enabled: Bool) {
        switch app {
        case .codex:
            watchCodex = enabled
        }
    }

    func soundID(for eventType: NotificationEventType) -> String {
        switch eventType {
        case .completion:
            SoundOption.completionID(completionSoundID)
        case .attention:
            SoundOption.attentionID(attentionSoundID)
        }
    }

    func soundID(for app: TargetApp, eventType: NotificationEventType) -> String {
        // Attention has its own urgent cue in both routing modes.
        guard eventType == .completion, soundRoutingMode == .app else {
            return soundID(for: eventType)
        }

        switch app {
        case .codex:
            return SoundOption.completionID(codexSoundID)
        }
    }

    mutating func setSoundID(_ soundID: String, for eventType: NotificationEventType) {
        switch eventType {
        case .completion:
            completionSoundID = SoundOption.completionID(soundID)
        case .attention:
            attentionSoundID = SoundOption.attentionID(soundID)
        }
    }

    mutating func setSoundID(_ soundID: String, for app: TargetApp) {
        switch app {
        case .codex:
            codexSoundID = SoundOption.completionID(soundID)
        }
    }

    func alertsEnabled(for eventType: NotificationEventType) -> Bool {
        switch eventType {
        case .completion:
            completionAlertsEnabled
        case .attention:
            attentionAlertsEnabled
        }
    }

    mutating func setAlertsEnabled(_ enabled: Bool, for eventType: NotificationEventType) {
        switch eventType {
        case .completion:
            completionAlertsEnabled = enabled
        case .attention:
            attentionAlertsEnabled = enabled
        }
    }

    func quietHoursContains(_ date: Date, calendar: Calendar = .current) -> Bool {
        guard quietHoursEnabled else { return false }

        let hour = calendar.component(.hour, from: date)

        if quietHoursStartHour == quietHoursEndHour {
            return true
        }

        if quietHoursStartHour < quietHoursEndHour {
            return (quietHoursStartHour..<quietHoursEndHour).contains(hour)
        }

        return hour >= quietHoursStartHour || hour < quietHoursEndHour
    }
}

extension UserPreferences {
    /// Decodes defensively so that adding new preference keys in later versions
    /// does not discard a user's previously saved settings. Missing keys fall
    /// back to the matching default value.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = UserPreferences.defaultValue

        // Invalid or newly introduced values must not wipe the rest of the profile.
        func field<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            (try? container.decode(T.self, forKey: key)) ?? fallback
        }
        func hour(_ key: CodingKeys, _ fallback: Int) -> Int {
            let value = field(key, fallback)
            return (0..<24).contains(value) ? value : fallback
        }

        watchCodex = field(.watchCodex, defaults.watchCodex)
        completionAlertsEnabled = field(.completionAlertsEnabled, defaults.completionAlertsEnabled)
        attentionAlertsEnabled = field(.attentionAlertsEnabled, defaults.attentionAlertsEnabled)
        completionSoundID = field(.completionSoundID, defaults.completionSoundID)
        attentionSoundID = field(.attentionSoundID, defaults.attentionSoundID)
        soundRoutingMode = field(.soundRoutingMode, defaults.soundRoutingMode)
        codexSoundID = field(.codexSoundID, defaults.codexSoundID)
        quietHoursEnabled = field(.quietHoursEnabled, defaults.quietHoursEnabled)
        quietHoursStartHour = hour(.quietHoursStartHour, defaults.quietHoursStartHour)
        quietHoursEndHour = hour(.quietHoursEndHour, defaults.quietHoursEndHour)
        quietHoursMode = field(.quietHoursMode, defaults.quietHoursMode)
        screenGlowEnabled = field(.screenGlowEnabled, defaults.screenGlowEnabled)
        notificationsEnabled = field(.notificationsEnabled, defaults.notificationsEnabled)
        customAttentionPhrases = field(.customAttentionPhrases, defaults.customAttentionPhrases)
        let decodedIntensity = field(.glowIntensity, defaults.glowIntensity)
        glowIntensity = GlowConfiguration(intensity: decodedIntensity).intensity
        // Reserve the two approved attention cues for attention; preserve all four
        // valid completion choices, routing mode and unrelated preferences.
        completionSoundID = SoundOption.completionID(completionSoundID)
        attentionSoundID = SoundOption.attentionID(attentionSoundID)
        codexSoundID = SoundOption.completionID(codexSoundID)
    }
}
