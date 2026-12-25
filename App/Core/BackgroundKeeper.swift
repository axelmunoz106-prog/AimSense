import AVFoundation

/// Mantiene la app viva en segundo plano mientras se juega, reproduciendo un
/// silencio en bucle (necesita `UIBackgroundModes: audio` en Info.plist).
final class BackgroundKeeper {
    static let shared = BackgroundKeeper()

    private var player: AVAudioPlayer?

    private init() {}

    func start() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try? session.setActive(true)
        if player == nil {
            player = try? AVAudioPlayer(data: Self.silence())
        }
        player?.numberOfLoops = -1
        player?.prepareToPlay()
        player?.play()
    }

    func stop() {
        player?.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Un WAV mono de un segundo con las muestras a cero.
    private static func silence() -> Data {
        let sampleRate: UInt32 = 8000
        let frames: UInt32 = sampleRate
        let dataBytes = frames * 2
        var d = Data()
        d.append(contentsOf: Array("RIFF".utf8))
        d.append(le(UInt32(36) + dataBytes))
        d.append(contentsOf: Array("WAVEfmt ".utf8))
        d.append(le(UInt32(16)))                 // tamaño del bloque fmt
        d.append(le(UInt16(1)))                  // PCM
        d.append(le(UInt16(1)))                  // mono
        d.append(le(sampleRate))
        d.append(le(sampleRate * 2))             // bytes por segundo
        d.append(le(UInt16(2)))                  // alineación de bloque
        d.append(le(UInt16(16)))                 // bits por muestra
        d.append(contentsOf: Array("data".utf8))
        d.append(le(dataBytes))
        d.append(Data(count: Int(dataBytes)))
        return d
    }

    private static func le<T: FixedWidthInteger>(_ value: T) -> Data {
        var x = value.littleEndian
        return withUnsafeBytes(of: &x) { Data($0) }
    }
}
