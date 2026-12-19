import Foundation
import FluidAudio

// Each capture owns an independent model session. Keep only recent timing labels
// outside the inference queue. Speech recognition continues even on overload.
public final class Diarization: @unchecked Sendable {
    private let queue = DispatchQueue(label:"Counterexample.Speakers",qos:.userInitiated)
    private let model: LSEENDDiarizer
    private let backlog = DispatchSemaphore(value:256)
    private let lock = NSLock()
    private var active = true
    private var segments: [DiarizerSegment] = []

    public init(url: URL) throws {
        let weights = try LSEENDModel(modelURL:url)
        var config = DiarizerTimelineConfig.default(numSpeakers:weights.metadata.maxSpeakers,frameDurationSeconds:weights.metadata.frameDurationSeconds)
        config.maxStoredFrames = 600
        model = try LSEENDDiarizer(model:weights,timelineConfig:config)
    }

    public func feed(_ samples: [Float], rate: Double) {
        guard backlog.wait(timeout:.now()) == .success else { cancel(); return }
        queue.async { [self] in
            defer { backlog.signal() }
            guard lock.withLock({ active }) else { return }
            do {
                if try model.process(samples:samples,sourceSampleRate:rate) != nil { publish() }
            } catch { cancel() }
        }
    }

    private func publish() {
        let latest = model.timeline.speakers.values.flatMap {
            $0.finalizedSegments.suffix(40) + $0.tentativeSegments
        }
        lock.withLock { segments = latest }
    }

    public func finish() async {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                do { try model.finalizeSession(); publish() } catch { cancel() }
                continuation.resume()
            }
        }
    }

    public func cancel() {
        lock.withLock { active = false; segments = [] }
    }

    public func speaker(start: Double, end: Double) -> Int? {
        guard start.isFinite, end.isFinite, end > start else { return nil }
        var durations: [Int:Double] = [:]
        let recent = lock.withLock { active ? segments : [] }
        for segment in recent {
            let overlap = min(end,Double(segment.endTime)) - max(start,Double(segment.startTime))
            if overlap > 0 { durations[segment.speakerIndex,default:0] += overlap }
        }
        let ranked = durations.sorted { $0.value > $1.value }
        guard let first = ranked.first, first.value >= max(0.12,(end-start)*0.4),
              first.value > (ranked.dropFirst().first?.value ?? 0) * 1.6 else { return nil }
        return first.key
    }
}
