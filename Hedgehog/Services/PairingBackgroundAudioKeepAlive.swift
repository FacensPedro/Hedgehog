import AVFoundation
import Darwin
import Foundation

@MainActor
final class PairingBackgroundAudioKeepAlive {
    static let shared = PairingBackgroundAudioKeepAlive()

    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var healthCheckTimer: Timer?
    private var activityCount = 0
    private var isEnabled = UserDefaults.standard.object(forKey: "silentAudioKeepAliveEnabled") as? Bool ?? true
    private var interruptionObserver: NSObjectProtocol?
    private var resetObserver: NSObjectProtocol?

    private init() {
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            Task { @MainActor in
                self?.handleInterruption(notification)
            }
        }

        resetObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.restartAfterMediaReset()
            }
        }
    }

    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: "silentAudioKeepAliveEnabled")
        guard activityCount > 0 else { return }
        if enabled {
            _ = startEngine()
        } else {
            stopEngine()
        }
    }

    @discardableResult
    func requestStart() -> Bool {
        guard isEnabled else { return false }
        activityCount += 1
        guard activityCount == 1 else {
            recoverIfNeeded()
            return engine?.isRunning == true && player?.isPlaying == true
        }
        return startEngine()
    }

    func requestStop() {
        activityCount = max(activityCount - 1, 0)
        guard activityCount == 0 else { return }
        stopEngine()
    }

    private func startEngine() -> Bool {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, options: [.mixWithOthers])
            try session.setActive(true)

            let engine = AVAudioEngine()
            let player = AVAudioPlayerNode()
            let format = engine.mainMixerNode.outputFormat(forBus: 0)
            guard format.sampleRate > 0,
                  format.channelCount > 0,
                  let buffer = AVAudioPCMBuffer(
                    pcmFormat: format,
                    frameCapacity: AVAudioFrameCount(max(1, Int(format.sampleRate / 10)))
                  ) else {
                throw PairingAudioError.invalidAudioFormat
            }

            buffer.frameLength = buffer.frameCapacity
            if let channels = buffer.floatChannelData {
                let byteCount = Int(buffer.frameLength) * MemoryLayout<Float>.size
                for channel in 0..<Int(format.channelCount) {
                    memset(channels[channel], 0, byteCount)
                }
            } else if let channels = buffer.int16ChannelData {
                let byteCount = Int(buffer.frameLength) * MemoryLayout<Int16>.size
                for channel in 0..<Int(format.channelCount) {
                    memset(channels[channel], 0, byteCount)
                }
            } else {
                throw PairingAudioError.unsupportedAudioFormat
            }

            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: format)
            player.scheduleBuffer(buffer, at: nil, options: .loops)
            engine.prepare()
            try engine.start()
            player.play()

            self.engine = engine
            self.player = player
            startHealthCheck()
            return true
        } catch {
            engine?.stop()
            engine = nil
            player?.stop()
            player = nil
            try? AVAudioSession.sharedInstance().setActive(
                false,
                options: .notifyOthersOnDeactivation
            )
            return false
        }
    }

    private func stopEngine() {
        healthCheckTimer?.invalidate()
        healthCheckTimer = nil
        player?.stop()
        engine?.stop()
        player = nil
        engine = nil
        try? AVAudioSession.sharedInstance().setActive(
            false,
            options: .notifyOthersOnDeactivation
        )
    }

    private func startHealthCheck() {
        healthCheckTimer?.invalidate()
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.recoverIfNeeded()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        healthCheckTimer = timer
    }

    private func recoverIfNeeded() {
        guard isEnabled, activityCount > 0,
              let engine,
              let player,
              !engine.isRunning || !player.isPlaying else { return }

        do {
            try AVAudioSession.sharedInstance().setActive(true)
            if !engine.isRunning {
                try engine.start()
            }
            player.play()
        } catch {
            // Retry on the next health check while the pairing operation is active.
        }
    }

    private func handleInterruption(_ notification: Notification) {
        guard isEnabled, activityCount > 0,
              let rawType = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              AVAudioSession.InterruptionType(rawValue: rawType) == .ended else { return }
        recoverIfNeeded()
    }

    private func restartAfterMediaReset() {
        guard isEnabled, activityCount > 0 else { return }
        stopEngine()
        _ = startEngine()
    }
}

private enum PairingAudioError: LocalizedError {
    case invalidAudioFormat
    case unsupportedAudioFormat

    var errorDescription: String? {
        switch self {
        case .invalidAudioFormat:
            return "The audio subsystem returned an invalid format."
        case .unsupportedAudioFormat:
            return "The audio subsystem returned an unsupported PCM format."
        }
    }
}
