import Foundation
import AVFoundation

/// Keeps Levior alive in the background during A->B route cruise, joystick movement, or drift simulation
/// using an in-memory zero-amplitude PCM WAV loop with `.mixWithOthers` so user media is never interrupted.
final class BackgroundKeepAliveManager {
    static let shared = BackgroundKeepAliveManager()

    private var player: AVAudioPlayer?
    private(set) var isActive: Bool = false

    func startIfNeeded() {
        guard !isActive else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            let wavData = Self.makeSilentWavData(durationSeconds: 2, sampleRate: 8000)
            let audioPlayer = try AVAudioPlayer(data: wavData, fileTypeHint: AVFileType.wav.rawValue)
            audioPlayer.numberOfLoops = -1
            audioPlayer.volume = 0.0
            audioPlayer.prepareToPlay()
            audioPlayer.play()
            self.player = audioPlayer
            self.isActive = true
        } catch {
            self.isActive = false
        }
    }

    func stop() {
        player?.stop()
        player = nil
        isActive = false
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }

    private static func makeSilentWavData(durationSeconds: Int, sampleRate: Int) -> Data {
        let numChannels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let numSamples = sampleRate * durationSeconds
        let dataSize = UInt32(numSamples * Int(numChannels) * Int(bitsPerSample / 8))
        let byteRate = UInt32(sampleRate * Int(numChannels) * Int(bitsPerSample / 8))
        let blockAlign = UInt16(numChannels * (bitsPerSample / 8))
        let chunkSize = 36 + dataSize

        var data = Data()
        data.append("RIFF".data(using: .ascii)!)
        data.append(littleEndianBytes(chunkSize))
        data.append("WAVE".data(using: .ascii)!)
        data.append("fmt ".data(using: .ascii)!)
        data.append(littleEndianBytes(UInt32(16)))
        data.append(littleEndianBytes(UInt16(1))) // PCM
        data.append(littleEndianBytes(numChannels))
        data.append(littleEndianBytes(UInt32(sampleRate)))
        data.append(littleEndianBytes(byteRate))
        data.append(littleEndianBytes(blockAlign))
        data.append(littleEndianBytes(bitsPerSample))
        data.append("data".data(using: .ascii)!)
        data.append(littleEndianBytes(dataSize))
        data.append(Data(count: Int(dataSize)))
        return data
    }

    private static func littleEndianBytes<T: FixedWidthInteger>(_ value: T) -> Data {
        var le = value.littleEndian
        return Data(bytes: &le, count: MemoryLayout<T>.size)
    }
}
