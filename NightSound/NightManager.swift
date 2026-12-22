import Foundation
import AVFoundation
import Combine

@MainActor
final class NightManager: NSObject, ObservableObject, AVAudioRecorderDelegate {
    @Published private(set) var nights: [NightRecord] = []
    @Published private(set) var recording = false
    @Published private(set) var elapsed: Double = 0
    @Published private(set) var levels: [Double] = Array(repeating: 0.08, count: 40)
    @Published private(set) var analyzing = false
    @Published private(set) var starting = false
    @Published var errorMessage: String?
    @Published private(set) var activeID: UUID?

    private var recorder: AVAudioRecorder?
    private var ticker: Timer?
    private var interruptionObserver: NSObjectProtocol?
    private var lastCheckpoint: Double = 0
    private var loadFailed = false

    override init() {
        super.init()
        do {
            nights = try NightFiles.load()
            // Preserve any recoverable file if the app was terminated during a recording.
            for index in nights.indices {
                if nights[index].analysis == .recording {
                    if let url = try? NightFiles.audio(nights[index]),
                       let file = try? AVAudioFile(forReading: url) {
                        nights[index].duration = Double(file.length) / file.processingFormat.sampleRate
                        nights[index].analysis = .pending
                    } else { nights[index].analysis = .unavailable }
                    nights[index].interruption = "Предыдущая запись завершилась неожиданно."
                } else if nights[index].analysis == .processing {
                    nights[index].analysis = .pending
                }
            }
            save()
        } catch {
            loadFailed = true
            errorMessage = "Не удалось открыть журнал записей: \(error.localizedDescription)"
        }

        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            if type == AVAudioSession.InterruptionType.began.rawValue {
                Task { @MainActor in
                    if self?.recording == true {
                        self?.stop(note: "Запись прервана звонком или системным событием.")
                    }
                }
            }
        }
    }

    var latest: NightRecord? { nights.first(where: { $0.analysis != .recording }) }
    var usedBytes: Int64 {
        nights.reduce(0) { total, night in
            guard let url = try? NightFiles.audio(night),
                  let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize else { return total }
            return total + Int64(size)
        }
    }

    func start(sensitivity: Double) async {
        guard !recording, !starting, !analyzing, !loadFailed else { return }
        starting = true
        defer { starting = false }
        guard await AVAudioApplication.requestRecordPermission() else {
            errorMessage = "Разрешите микрофон в Настройки → Конфиденциальность и безопасность → Микрофон."
            return
        }
        if let bytes = NightFiles.availableBytes(), bytes < 250_000_000 {
            errorMessage = "Освободите не менее 250 МБ памяти для ночной записи."
            return
        }
        var night = NightRecord(date: Date())
        night.sensitivity = sensitivity
        do {
            let url = try NightFiles.audio(night)
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker])
            try session.setActive(true)
            let settings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey: 22_050.0,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 32_000,
                AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue
            ]
            let newRecorder = try AVAudioRecorder(url: url, settings: settings)
            newRecorder.delegate = self
            newRecorder.isMeteringEnabled = true
            nights.insert(night, at: 0)
            do { try NightFiles.save(nights) } catch {
                nights.removeAll { $0.id == night.id }
                throw error
            }
            guard newRecorder.prepareToRecord(), newRecorder.record() else {
                nights.removeAll { $0.id == night.id }
                save()
                try? FileManager.default.removeItem(at: url)
                throw NSError(domain: "NightSound", code: 1, userInfo: [NSLocalizedDescriptionKey: "Микрофон не начал запись."])
            }
            try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: url.path)
            recorder = newRecorder
            activeID = night.id
            elapsed = 0
            lastCheckpoint = 0
            recording = true
            levels = Array(repeating: 0.08, count: 40)
            let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.tick() }
            }
            ticker = timer
            RunLoop.main.add(timer, forMode: .common)
        } catch {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            errorMessage = "Не удалось начать запись: \(error.localizedDescription)"
        }
    }

    private func tick() {
        guard let recorder, recording else { return }
        guard recorder.isRecording else {
            stop(note: "Система остановила запись.")
            return
        }
        elapsed = recorder.currentTime
        recorder.updateMeters()
        let power = Double(recorder.averagePower(forChannel: 0))
        levels.append(max(0.06, min(1.0, pow(10, (power + 12) / 40))))
        if levels.count > 40 { levels.removeFirst() }
        if elapsed - lastCheckpoint >= 30, let index = nights.firstIndex(where: { $0.id == activeID }) {
            nights[index].duration = elapsed
            save()
            lastCheckpoint = elapsed
            if let bytes = NightFiles.availableBytes(), bytes < 50_000_000 {
                stop(note: "Запись остановлена: недостаточно свободной памяти.")
            }
        }
    }

    func stop(note: String? = nil) {
        guard recording, let id = activeID else { return }
        ticker?.invalidate()
        ticker = nil
        let recordedTime = max(elapsed, recorder?.currentTime ?? 0)
        recording = false
        activeID = nil
        recorder?.stop()
        recorder = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        guard let index = nights.firstIndex(where: { $0.id == id }) else { return }
        var night = nights[index]
        night.duration = recordedTime
        if let url = try? NightFiles.audio(night), let file = try? AVAudioFile(forReading: url) {
            night.duration = Double(file.length) / file.processingFormat.sampleRate
        }
        night.analysis = .pending
        night.interruption = note
        nights[index] = night
        elapsed = 0
        save()
        analyze(id)
    }

    func analyze(_ id: UUID) {
        guard !recording, !analyzing,
              let index = nights.firstIndex(where: { $0.id == id }),
              let url = try? NightFiles.audio(nights[index]) else { return }
        let night = nights[index]
        analyzing = true
        nights[index].analysis = .processing
        save()
        DispatchQueue.global(qos: .userInitiated).async {
            let result = NightAnalysis.analyze(url: url, duration: night.duration, sensitivity: night.sensitivity)
            Task { @MainActor in
                if let index = self.nights.firstIndex(where: { $0.id == id }) {
                    self.nights[index].events = result.events
                    self.nights[index].analysis = result.state
                    self.save()
                }
                self.analyzing = false
            }
        }
    }

    func delete(_ id: UUID) {
        guard !recording, !analyzing,
              let night = nights.first(where: { $0.id == id }),
              let url = try? NightFiles.audio(night) else { return }
        do {
            if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
            nights.removeAll { $0.id == id }
            save()
        } catch { errorMessage = "Не удалось удалить запись: \(error.localizedDescription)" }
    }

    private func save() {
        guard !loadFailed else { return }
        do { try NightFiles.save(nights) }
        catch { errorMessage = "Ошибка сохранения журнала: \(error.localizedDescription)" }
    }

    nonisolated func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: Error?) {
        Task { @MainActor in
            self.stop(note: "Ошибка записи звука.")
        }
    }

    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        if !flag {
            Task { @MainActor in
                self.stop(note: "Запись завершилась неожиданно.")
            }
        }
    }
}

@MainActor
final class NightPlayer: NSObject, ObservableObject {
    @Published private(set) var playing = false
    @Published private(set) var position: Double = 0
    @Published private(set) var duration: Double = 0
    @Published var error: String?
    private var player: AVAudioPlayer?
    private var endLimit: Double?
    private var timer: Timer?

    func load(_ night: NightRecord) {
        stop()
        do {
            let url = try NightFiles.audio(night)
            player = try AVAudioPlayer(contentsOf: url)
            duration = player?.duration ?? 0
            position = 0
        } catch {
            player = nil
            self.error = "Аудиофайл недоступен."
        }
    }
    func play(from: Double? = nil, to: Double? = nil) {
        guard let player else { return }
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback)
            try AVAudioSession.sharedInstance().setActive(true)
            if let from { player.currentTime = min(max(0, from), player.duration) }
            if player.currentTime >= player.duration { player.currentTime = 0 }
            endLimit = to
            guard player.play() else { return }
            playing = true
            timer?.invalidate()
            let t = Timer(timeInterval: 0.15, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.tick() }
            }
            timer = t
            RunLoop.main.add(t, forMode: .common)
        } catch { self.error = error.localizedDescription }
    }
    private func tick() {
        guard let player else { return }
        position = player.currentTime
        if !player.isPlaying || (endLimit != nil && position >= endLimit!) {
            pause()
        }
    }
    func seek(_ newValue: Double) {
        guard let player else { return }
        endLimit = nil
        player.currentTime = min(max(0, newValue), player.duration)
        position = player.currentTime
    }
    func pause() {
        player?.pause()
        playing = false
        timer?.invalidate()
        timer = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
    func stop() {
        player?.stop()
        timer?.invalidate()
        timer = nil
        playing = false
        endLimit = nil
    }
}
