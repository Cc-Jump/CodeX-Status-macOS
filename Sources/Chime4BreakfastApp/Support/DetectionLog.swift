import Foundation
import OSLog

/// Metadata only: never log prompts, replies, window titles, or AX text values.
/// The opt-in file is private and bounded; normal operation uses unified logs.
enum DetectionLog {
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "io.github.cc-jump.codex-status", category: "Detection")

    static func write(_ metadata: String) {
        if ["tick ", "window ", "windows ", "ax-event ", "evidence "].contains(where: { metadata.hasPrefix($0) }) {
            logger.debug("\(metadata, privacy: .public)")
        } else {
            logger.info("\(metadata, privacy: .public)")
        }
    }
}
