import Foundation
import AVFoundation

/// Generates a tiny silent PCM WAV in memory and loops it with `.mixWithOthers`
/// ONLY while user explicitly runs ReplayKit screen search or PiP.
/// Properly handles AVAudioSession interruptions so other apps (e.g. Taobao video) are never stalled.
public final class SilentAudioKeeper: NSObject {
    public static let shared = SilentAudioKeeper()
    private var player: AVAudioPlayer?
    private var shouldBeRunning = false
    private var interruptionObserver: NSObjectProtocol?
    public private(set) var isRunning = false

    private override init() {
        super.init()
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] note in
            self?.handleInterruption(note)
        }
    }

    deinit {
        if let obs = interruptionObserver {
            NotificationCenter.default.removeObserver(obs)
        }
    }

    public func start() {
        shouldBeRunning = true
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
        shouldBeRunning = false
        player?.stop()
        player = nil
        isRunning = false
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }

    private func handleInterruption(_ notification: Notification) {
        guard let info = notification.userInfo,
              let rawType = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: rawType) else {
            return
        }
        switch type {
        case .began:
            player?.pause()
            isRunning = false
        case .ended:
            guard shouldBeRunning else { return }
            let rawOpt = info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let options = AVAudioSession.InterruptionOptions(rawValue: rawOpt)
            if options.contains(.shouldResume) {
                try? AVAudioSession.sharedInstance().setActive(true)
                player?.play()
                isRunning = player?.isPlaying ?? false
            }
        @unknown default:
            break
        }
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
