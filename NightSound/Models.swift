import Foundation
import AVFoundation
import SoundAnalysis
import CoreMedia

struct NightEvent: Codable, Identifiable, Hashable {
    var id = UUID()
    var start: Double
    var end: Double
    var confidence: Double?
    var peakDBFS: Double?
    var duration: Double { max(0, end - start) }
}

enum AnalysisState: String, Codable, Hashable {
    case recording, pending, processing, classified, levelOnly, unavailable
    var title: String {
        switch self {
        case .recording: return "Запись"
        case .pending: return "Ожидает анализа"
        case .processing: return "Анализ звука"
        case .classified: return "Возможный храп"
        case .levelOnly: return "Звуковые события"
        case .unavailable: return "Анализ недоступен"
        }
    }
}

struct NightRecord: Codable, Identifiable, Hashable {
    var id = UUID()
    var date: Date
    var duration: TimeInterval = 0
    var events: [NightEvent] = []
    var analysis: AnalysisState = .recording
    var interruption: String?
    var sensitivity: Double = 0.5
    var filename: String { id.uuidString + ".m4a" }
    var eventDuration: Double { events.reduce(0) { $0 + $1.duration } }
}

func clockString(_ seconds: Double) -> String {
    let n = Int(max(0, seconds))
    return String(format: "%02d:%02d:%02d", n / 3600, (n / 60) % 60, n % 60)
}

func shortDuration(_ seconds: Double) -> String {
    let n = Int(max(0, seconds))
    if n >= 3600 { return "\(n / 3600) ч \((n / 60) % 60) мин" }
    if n >= 60 { return "\(n / 60) мин \(n % 60) с" }
    return "\(n) с"
}

func nightDate(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "ru_RU")
    formatter.dateFormat = "d MMMM, EEEE"
    return formatter.string(from: date)
}

func eventTime(_ date: Date, _ offset: Double) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "ru_RU")
    formatter.dateFormat = "HH:mm:ss"
    return formatter.string(from: date.addingTimeInterval(offset))
}

enum NightFiles {
    static func folder() throws -> URL {
        let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true)
        var folder = base.appendingPathComponent("NightSound", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        return folder
    }
    static func audio(_ night: NightRecord) throws -> URL {
        try folder().appendingPathComponent(night.filename)
    }
    static func load() throws -> [NightRecord] {
        let url = try folder().appendingPathComponent("nights.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try JSONDecoder().decode([NightRecord].self, from: Data(contentsOf: url))
    }
    static func save(_ nights: [NightRecord]) throws {
        let url = try folder().appendingPathComponent("nights.json")
        try JSONEncoder().encode(nights).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
    static func availableBytes() -> Int64? {
        guard let directory = try? folder(),
              let values = try? directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        else { return nil }
        return values.volumeAvailableCapacityForImportantUsage
    }
}

struct EventMerger {
    private(set) var events: [NightEvent] = []
    mutating func add(start: Double, end: Double, confidence: Double? = nil, peak: Double? = nil,
                      maxGap: Double = 1.5) {
        guard end > start else { return }
        if var last = events.last, start <= last.end + maxGap {
            last.end = max(last.end, end)
            if let confidence { last.confidence = max(last.confidence ?? 0, confidence) }
            if let peak { last.peakDBFS = max(last.peakDBFS ?? -160, peak) }
            events[events.count - 1] = last
        } else {
            events.append(NightEvent(start: start, end: end, confidence: confidence, peakDBFS: peak))
        }
    }
}

private final class SnoreObserver: NSObject, SNResultsObserving {
    private let lock = NSLock()
    private var merger = EventMerger()
    private var failure: Error?
    private let threshold: Double
    private let duration: Double

    init(threshold: Double, duration: Double) {
        self.threshold = threshold
        self.duration = duration
    }

    func request(_ request: SNRequest, didProduce result: SNResult) {
        guard let value = result as? SNClassificationResult,
              let match = value.classifications.first(where: { $0.identifier.lowercased().contains("snor") }),
              match.confidence >= threshold else { return }
        let start = max(0, CMTimeGetSeconds(value.timeRange.start))
        let end = min(duration, start + CMTimeGetSeconds(value.timeRange.duration))
        guard start.isFinite, end.isFinite else { return }
        lock.lock()
        merger.add(start: start, end: end, confidence: match.confidence)
        lock.unlock()
    }

    func request(_ request: SNRequest, didFailWithError error: Error) {
        lock.lock()
        failure = error
        lock.unlock()
    }

    func requestDidComplete(_ request: SNRequest) {}

    func result() throws -> [NightEvent] {
        lock.lock()
        defer { lock.unlock() }
        if let failure { throw failure }
        return merger.events.filter { $0.duration >= 0.5 }
    }
}

enum NightAnalysis {
    struct Result {
        var events: [NightEvent]
        var state: AnalysisState
    }
    // Called on a background queue, never in the UI thread.
    static func analyze(url: URL, duration: Double, sensitivity: Double) -> Result {
        do {
            // Use the system's sound classifier only if it actually offers a snore label.
            let request = try SNClassifySoundRequest(classifierIdentifier: .version1)
            if request.knownClassifications.contains(where: { $0.lowercased().contains("snor") }) {
                let analyzer = try SNAudioFileAnalyzer(url: url)
                let observer = SnoreObserver(threshold: 0.70 - sensitivity * 0.40, duration: duration)
                try analyzer.add(request, withObserver: observer)
                analyzer.analyze()
                return Result(events: try observer.result(), state: .classified)
            }
        } catch {
            // Fall back to non-specific acoustic events; never claim that loudness is snoring.
        }
        do {
            let events = try acousticEvents(url: url, sensitivity: sensitivity)
            return Result(events: events, state: .levelOnly)
        } catch {
            return Result(events: [], state: .unavailable)
        }
    }

    static func acousticEvents(url: URL, sensitivity: Double) throws -> [NightEvent] {
        let file = try AVAudioFile(forReading: url)
        let rate = file.processingFormat.sampleRate
        let capacity = AVAudioFrameCount(max(1, rate * 0.25))
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: capacity)
        else { throw CocoaError(.fileReadCorruptFile) }
        let threshold = -25.0 - 26.0 * sensitivity
        var merger = EventMerger()
        while file.framePosition < file.length {
            let start = Double(file.framePosition) / rate
            let count = AVAudioFrameCount(min(Int64(capacity), file.length - file.framePosition))
            try file.read(into: buffer, frameCount: count)
            guard buffer.frameLength > 0 else { break }
            guard let channel = buffer.floatChannelData?[0] else { throw CocoaError(.fileReadCorruptFile) }
            var sum = 0.0
            let frames = Int(buffer.frameLength)
            for i in 0..<frames {
                let x = Double(channel[i])
                sum += x * x
            }
            let rms = sqrt(sum / Double(frames))
            let db = 20 * log10(max(rms, 1e-8))
            if db >= threshold {
                merger.add(start: start, end: Double(file.framePosition) / rate, peak: db, maxGap: 1.0)
            }
        }
        return merger.events.filter { $0.duration >= 0.5 }
    }
}
