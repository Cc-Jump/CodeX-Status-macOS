import Foundation

/// Preview choices are independent of which applications can be monitored.
enum GlowPreviewColor: String, CaseIterable, Identifiable {
    case starSeaBlue
    case sunsetOrange

    var id: String { rawValue }
    var title: String {
        switch self {
        case .starSeaBlue: L10n.text("Star sea blue")
        case .sunsetOrange: L10n.text("Sunset orange")
        }
    }
    // Original source tint values. The approved mist artwork stays unchanged.
    var tintHex: String {
        switch self {
        case .starSeaBlue: "#3025FF"
        case .sunsetOrange: "#F06139"
        }
    }
}
