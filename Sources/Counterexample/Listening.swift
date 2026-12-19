import AVFoundation
import ScreenCaptureKit
import Speech
import Engine

enum AudioSource: String, CaseIterable {
    case both = "Both"
    case system = "Mac audio"
    case microphone = "Microphone"

    var channels: [AudioSource] { self == .both ? [.microphone, .system] : [self] }
    var instructions: String {
        switch self {
        case .both: return "Your microphone is labeled You. Other voices get estimated speaker labels. Mac audio includes all apps. Use headphones to avoid echoes."
        case .system: return "Estimate speakers from all Mac audio. Your microphone stays off."
        case .microphone: return "Hear the room through your microphone. Estimate individual speakers in the room, including you."
        }
    }
}

// Each source has its own resampler, time line and on-device recognizer.
final class SpeechLane {
    enum Failure: Error { case missingModel }
    private let speakers: Diarization?
    private let analyzer: SpeechAnalyzer
    private let input: AsyncStream<AnalyzerInput>.Continuation
    private var results: Task<Void, Never>?
    private var converter: AVAudioConverter?
    private let format: AVAudioFormat
    private let failure: () -> Void

    @MainActor
    init(speakers: Diarization?, update: @escaping (String,Bool,Int?) -> Void, failure: @escaping () -> Void) async throws {
        self.speakers = speakers
        let transcriber = SpeechTranscriber(locale: Locale(identifier:"en-US"),preset:.timeIndexedProgressiveTranscription)
        guard let target = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith:[transcriber]) else {
            throw Failure.missingModel
        }
        format = target
        self.failure = failure
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy:.bufferingOldest(256))
        input = continuation
        analyzer = SpeechAnalyzer(modules:[transcriber])
        try await analyzer.prepareToAnalyze(in:target)
        try await analyzer.start(inputSequence:stream)
        results = Task {
            do {
                for try await result in transcriber.results {
                    guard !Task.isCancelled else { return }
                    let words = String(result.text.characters).trimmingCharacters(in:.whitespacesAndNewlines)
                    guard result.isFinal, let speakers else { update(words,result.isFinal,nil); continue }
                    let range = result.range
                    let id = speakers.speaker(start:range.start.seconds,end:range.end.seconds)
                    update(words,true,id)
                }
            } catch { if !Task.isCancelled { failure() } }
        }
    }

    // Called serially on the capture queue for this input.
    func feed(_ buffer: AVAudioPCMBuffer) {
        if converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from:buffer.format,to:format)
        }
        let capacity = ceil(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate) + 64
        guard let converter, let pcm = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(capacity)) else {
            failure()
            return
        }
        var offered = false
        var error: NSError?
        let status = converter.convert(to:pcm,error:&error) { _, state in
            if offered { state.pointee = .noDataNow; return nil }
            offered = true
            state.pointee = .haveData
            return buffer
        }
        guard status != .error else { failure(); return }
        guard pcm.frameLength > 0 else { return }
        if let speakers {
            let count = Int(pcm.frameLength)
            if let data = pcm.int16ChannelData {
                speakers.feed(UnsafeBufferPointer(start:data[0],count:count).map { Float($0) / 32768 },rate:format.sampleRate)
            } else if let data = pcm.floatChannelData {
                speakers.feed(Array(UnsafeBufferPointer(start:data[0],count:count)),rate:format.sampleRate)
            }
        }
        if case .dropped = input.yield(AnalyzerInput(buffer:pcm)) { failure() }
    }

    func finish() async throws {
        await speakers?.finish()
        input.finish()
        try await analyzer.finalizeAndFinishThroughEndOfInput()
        await results?.value
    }

    func cancel() {
        speakers?.cancel()
        results?.cancel()
        input.finish()
        Task { [analyzer] in await analyzer.cancelAndFinishNow() }
    }
}

private final class CaptureOutput: NSObject, SCStreamOutput, SCStreamDelegate {
    let lanes: [AudioSource:SpeechLane]
    let disconnected: () -> Void
    init(_ lanes: [AudioSource:SpeechLane], disconnected: @escaping () -> Void) {
        self.lanes = lanes
        self.disconnected = disconnected
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio || type == .microphone, sample.isValid, sample.dataReadiness == .ready,
              sample.numSamples > 0, let lane = lanes[type == .audio ? .system : .microphone] else { return }
        let frames = AVAudioFrameCount(sample.numSamples)
        guard let desc = sample.formatDescription else { disconnected(); return }
        let format = AVAudioFormat(cmAudioFormatDescription:desc)
        guard let pcm = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:frames) else { disconnected(); return }
        pcm.frameLength = frames
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sample,at:0,frameCount:Int32(frames),
                 into:pcm.mutableAudioBufferList) == noErr else { disconnected(); return }
        lane.feed(pcm)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) { disconnected() }
}

@MainActor
final class Listening: ObservableObject {
    @Published private(set) var status: String?
    @Published private(set) var partial = ""
    @Published var problem: String?
    private var run = UUID()
    private(set) var lanes: [AudioSource:SpeechLane] = [:]
    private var pending: [AudioSource:String] = [:]
    private var output: CaptureOutput?
    private var stream: SCStream?
    private var engine: AVAudioEngine?
    var onTurn: ((AudioSource,String,Int?) -> Void)?

    func configuration(_ selected: AudioSource) -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.captureMicrophone = selected == .both
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 16000
        config.channelCount = 1
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value:1,timescale:1)
        return config
    }

    func receiver(_ selected: AudioSource, source: AudioSource) -> (String,Bool,Int?) -> Void {
        let token = run
        return { [weak self] words, final, voice in
            guard let self, token == self.run else { return }
            self.pending[source] = final ? nil : words
            self.partial = selected.channels.compactMap { key in
                self.pending[key].map { key.rawValue + " · " + $0 }
            }.joined(separator:"\n")
            if final && !words.isEmpty { self.onTurn?(source,words,voice) }
        }
    }

    func prepare(_ selected: AudioSource, modelURL: URL? = Bundle.main.url(forResource:"Speakers",withExtension:"mlmodelc")) async throws {
        let token = run
        guard await SpeechTranscriber.installedLocales.contains(where:{ $0.identifier.replacingOccurrences(of:"-",with:"_") == "en_US" }) else {
            throw SpeechLane.Failure.missingModel
        }
        for source in selected.channels {
            guard token == run else { throw CancellationError() }
            var speakers: Diarization?
            let separate = source == .system || selected == .microphone
            if separate, let modelURL {
                speakers = await Task.detached { try? Diarization(url:modelURL) }.value
                guard token == run else { throw CancellationError() }
            }
            if separate && speakers == nil { problem = "Speaker estimates unavailable. Showing the audio source instead." }
            let lane = try await SpeechLane(speakers:speakers,update: receiver(selected,source:source),failure:{ [weak self] in
                DispatchQueue.main.async {
                    guard let self, self.run == token else { return }
                    self.fail("Couldn’t transcribe \(source.rawValue). Check the device or try one audio source.")
                }
            })
            guard token == run else { lane.cancel(); throw CancellationError() }
            lanes[source] = lane
        }
    }

    func start(_ selected: AudioSource) {
        guard status == nil else { return }
        problem = nil
        status = "Starting…"
        let token = UUID()
        run = token
        Task {
            var message = "Couldn’t start on-device US English transcription. Check installed speech models or try a single input."
            do {
                if selected != .system {
                    let allowed = await AVCaptureDevice.requestAccess(for:.audio)
                    guard token == run else { return }
                    guard allowed else { return fail("Allow Microphone access in System Settings or choose Mac audio.") }
                }
                try await prepare(selected)
                guard token == run else { return }
                if selected == .microphone, let lane = lanes[.microphone] {
                    message = "Couldn’t start the microphone. Check the selected audio input."
                    let mic = AVAudioEngine()
                    let node = mic.inputNode
                    let format = node.outputFormat(forBus:0)
                    guard format.sampleRate > 0, format.channelCount > 0 else { return fail(message) }
                    node.installTap(onBus:0,bufferSize:1024,format:format) { buffer,_ in lane.feed(buffer) }
                    engine = mic
                    try mic.start()
                } else {
                    message = "Mac audio unavailable. Check Screen & System Audio Recording access, then reopen Counterexample."
                    let content = try await SCShareableContent.excludingDesktopWindows(true,onScreenWindowsOnly:true)
                    guard token == run else { return }
                    guard let display = content.displays.first else { return fail("No display for Mac audio.") }
                    let config = configuration(selected)
                    let sink = CaptureOutput(lanes) { [weak self] in
                        DispatchQueue.main.async {
                            guard let self, self.run == token else { return }
                            self.fail("Audio stopped. Check your inputs and restart listening.")
                        }
                    }
                    output = sink
                    let filter = SCContentFilter(display:display,excludingWindows:[])
                    let capture = SCStream(filter:filter,configuration:config,delegate:sink)
                    let queue = DispatchQueue(label:"Counterexample.Audio")
                    try capture.addStreamOutput(sink,type:.audio,sampleHandlerQueue:queue)
                    if selected == .both { try capture.addStreamOutput(sink,type:.microphone,sampleHandlerQueue:queue) }
                    stream = capture
                    try await capture.startCapture()
                    guard token == run else { try? await capture.stopCapture(); return }
                }
                status = selected.rawValue
            } catch {
                if token == run { fail(message) }
            }
        }
    }

    func stop(keepLast: Bool = true) {
        run = UUID()
        if let stream { Task { try? await stream.stopCapture() } }
        stream = nil
        output = nil
        engine?.inputNode.removeTap(onBus:0)
        engine?.stop()
        engine = nil
        lanes.values.forEach { $0.cancel() }
        lanes.removeAll()
        if keepLast {
            for (source,text) in pending where !text.isEmpty { onTurn?(source,text,nil) }
        }
        pending.removeAll()
        partial = ""
        status = nil
        onTurn = nil
    }

    private func fail(_ message: String) {
        stop()
        problem = message
    }
}
