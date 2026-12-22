import XCTest
import AVFoundation
import CryptoKit
@testable import Chime4BreakfastApp

final class SoundCatalogTests: XCTestCase {
    func test_catalog_and_packaged_audio_contain_only_six_approved_custom_cues() throws {
        let ids = SoundOption.catalog.map(\.id)
        XCTAssertEqual(ids.count, 6)
        XCTAssertEqual(Set(ids).count, 6)
        let files = try XCTUnwrap(Bundle.main.resourceURL).appendingPathComponent("")
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: files, includingPropertiesForKeys: nil))
        let wavs = enumerator.compactMap { $0 as? URL }.filter { $0.pathExtension == "wav" }
        XCTAssertEqual(Set(wavs.map(\.lastPathComponent)), Set(SoundOption.catalog.map(\.filename)))
        XCTAssertEqual(wavs.count, 6)
        for option in SoundOption.catalog {
            let name = URL(fileURLWithPath: option.filename).deletingPathExtension().lastPathComponent
            let url = try XCTUnwrap(Bundle.main.url(forResource: name, withExtension: "wav"))
            let file = try AVAudioFile(forReading: url)
            XCTAssertEqual(file.fileFormat.channelCount, 2)
            XCTAssertEqual(file.fileFormat.sampleRate, 44100)
            XCTAssertGreaterThan(file.length, 22050)
            let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
            try file.read(into: pcm)
            XCTAssertEqual(Int64(pcm.frameLength), file.length)
            let channels = try XCTUnwrap(pcm.floatChannelData)
            for channel in 0..<2 {
                let samples = UnsafeBufferPointer(start: channels[channel], count: Int(pcm.frameLength))
                XCTAssertTrue(samples.allSatisfy { $0.isFinite && abs($0) < 0.26 })
                XCTAssertTrue(samples.contains { abs($0) > 0.02 }, "Silent channel in \(option.filename)")
            }
        }
    }

    func testSelectedAttentionCuesMatchAuditionsExactlyAndStayOutOfCompletionChoices() throws {
        for (name, seconds, sha) in [
            ("chime-crystal-attention", 1.22, "4c06e7881f627223fdc548f53839507064b604439cfadf50b6160176758919f7"),
            ("chime-gravity-attention", 1.35, "6f58e5231fc54ba773c86267165d989d7649961988ae7519006d540ad4252c9a")
        ] {
            let url = try XCTUnwrap(Bundle.main.url(forResource: name, withExtension: "wav"))
            let file = try AVAudioFile(forReading: url)
            XCTAssertEqual(Double(file.length) / file.fileFormat.sampleRate, seconds, accuracy: 0.001)
            let actual = SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
            XCTAssertEqual(actual, sha)
            XCTAssertFalse(SoundOption.completionCatalog.map(\.filename).contains(url.lastPathComponent))
        }
        XCTAssertNil(Bundle.main.url(forResource: "chime-twin-stars", withExtension: "wav"))
    }

    @MainActor
    func test_sound_engine_prepares_selected_catalog_sound_for_playback() {
        let engine = SoundEngine()
        XCTAssertTrue(engine.play(soundID: "breath-air"))
        let player = activePlayer(from: engine)
        XCTAssertNotNil(player)
        XCTAssertEqual(player?.volume, 1.0)
    }

    @MainActor
    func test_removed_spoken_cues_are_rejected_without_a_player() {
        let engine = SoundEngine()
        XCTAssertFalse(engine.play(soundID: "spoken-codex"))
        XCTAssertFalse(engine.play(soundID: "spoken-claude"))
        XCTAssertNil(activePlayer(from: engine))
    }

    @MainActor
    private func activePlayer(from engine: SoundEngine) -> AVAudioPlayer? {
        let optional = Mirror(reflecting: engine).children.first { $0.label == "activePlayer" }?.value
        return optional.flatMap { Mirror(reflecting: $0).children.first?.value as? AVAudioPlayer }
    }
}
