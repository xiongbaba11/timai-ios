import Foundation
import AVFoundation

/// Generates a tiny silent PCM WAV in memory and loops it with `.mixWithOthers`
/// so ReplayKit screen search & Picture-in-Picture stay alive in the background.
public final class SilentAudioKeeper: NSObject {
    public static let shared = SilentAudioKeeper()
    private var player: AVAudioPlayer?
    public private(set) var isRunning = false

    private override init() {
        super.init()
    }

    public func start() {
        guard !isRunning else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            let wavData = Self.makeSilentWAV(durationSeconds: 1.0, sampleRate: 8000)
            let audioPlayer = try AVAudioPlayer(data: wavData, fileTypeHint: AVFileType.wav.rawValue)
            audioPlayer.numberOfLoops = -1
            audioPlayer.volume = 0.0
            audioPlayer.prepareToPlay()
            audioPlayer.play()
            self.player = audioPlayer
            self.isRunning = true
        } catch {
            self.isRunning = false
        }
    }

    public func stop() {
        player?.stop()
        player = nil
        isRunning = false
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }

    /// Synthesizes a valid 16-bit mono silent WAV buffer (no bundled audio asset needed).
    private static func makeSilentWAV(durationSeconds: Double, sampleRate: UInt32) -> Data {
        let numSamples = UInt32(durationSeconds * Double(sampleRate))
        let channels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let byteRate = sampleRate * UInt32(channels) * UInt32(bitsPerSample / 8)
        let blockAlign = channels * (bitsPerSample / 8)
        let dataSize = numSamples * UInt32(blockAlign)
        let chunkSize = 36 + dataSize

        var d = Data(capacity: Int(44 + dataSize))
        func appendLE<T: FixedWidthInteger>(_ val: T) {
            var le = val.littleEndian
            withUnsafeBytes(of: &le) { d.append(contentsOf: $0) }
        }

        d.append(contentsOf: "RIFF".utf8)
        appendLE(chunkSize)
        d.append(contentsOf: "WAVE".utf8)
        d.append(contentsOf: "fmt ".utf8)
        appendLE(UInt32(16))
        appendLE(UInt16(1)) // PCM
        appendLE(channels)
        appendLE(sampleRate)
        appendLE(byteRate)
        appendLE(blockAlign)
        appendLE(bitsPerSample)
        d.append(contentsOf: "data".utf8)
        appendLE(dataSize)
        d.append(Data(count: Int(dataSize)))
        return d
    }
}
