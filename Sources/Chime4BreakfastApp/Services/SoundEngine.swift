import AVFoundation

@MainActor
protocol SoundPlaying: AnyObject {
    @discardableResult
    func play(soundID: String) -> Bool
}

@MainActor
final class SoundEngine: SoundPlaying {
    private var activePlayer: AVAudioPlayer?
    private var releaseTask: Task<Void, Never>?

    @discardableResult
    func play(soundID: String) -> Bool {
        guard let option = SoundOption.option(for: soundID) else {
            chimeDebugLog("SOUND invalid id=\(soundID)")
            return false
        }

        guard let url = bundledSoundURL(named: option.filename) else {
            chimeDebugLog("SOUND missing filename=\(option.filename)")
            return false
        }

        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.volume = 1.0
            player.prepareToPlay()

            releaseTask?.cancel()
            activePlayer?.stop()
            guard player.play() else {
                activePlayer = nil
                releaseTask = nil
                return false
            }
            activePlayer = player
            releaseTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(player.duration + 0.15))
                guard !Task.isCancelled, self?.activePlayer === player else { return }
                self?.activePlayer = nil
            }
            chimeDebugLog(
                "SOUND play id=\(soundID) file=\(url.lastPathComponent) started=true duration=\(player.duration)"
            )

            return true
        } catch {
            chimeDebugLog("SOUND error id=\(soundID) file=\(url.lastPathComponent) error=\(error.localizedDescription)")
            return false
        }
    }

    private func bundledSoundURL(named filename: String) -> URL? {
        let fileURL = URL(fileURLWithPath: filename)
        let name = fileURL.deletingPathExtension().lastPathComponent
        let ext = fileURL.pathExtension
        guard !name.isEmpty, !ext.isEmpty else { return nil }

        return Bundle.main.url(forResource: name, withExtension: ext)
            ?? Bundle.main.url(forResource: name, withExtension: ext, subdirectory: "Sounds")
    }
}
