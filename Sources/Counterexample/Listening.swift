import AVFoundation
import ScreenCaptureKit
import Speech
import OSLog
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
    let lane: SpeechLane
    let disconnected: () -> Void
    init(_ lane: SpeechLane, disconnected: @escaping () -> Void) {
        self.lane = lane
        self.disconnected = disconnected
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, sample.isValid, sample.dataReadiness == .ready,
              sample.numSamples > 0 else { return }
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
    private var starting = false
    private(set) var lanes: [AudioSource:SpeechLane] = [:]
    private var pending: [AudioSource:String] = [:]
    private var output: CaptureOutput?
    private var stream: SCStream?
    private var engine: AVAudioEngine?
    var onTurn: ((AudioSource,String,Int?) -> Void)?

    func configuration(_ selected: AudioSource) -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        config.capturesAudio = selected != .microphone
        config.captureMicrophone = false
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
            // Both can receive Mac results before the microphone starts. A failed
            // start must neither submit final turns nor leave partial turns to flush.
            guard let self, token == self.run, !self.starting else { return }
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

    struct Inputs {
        var microphoneStatus: @MainActor () -> AVAuthorizationStatus = { AVCaptureDevice.authorizationStatus(for:.audio) }
        var requestMicrophone: @MainActor () async -> Bool = { await AVCaptureDevice.requestAccess(for:.audio) }
        var prepare: @MainActor (Listening,AudioSource) async throws -> Void = { try await $0.prepare($1) }
        var startMac: @MainActor (Listening) async throws -> Void = { try await $0.startMac() }
        var startMic: @MainActor (Listening) throws -> Void = { try $0.startMic() }
        var stop: @MainActor (Listening) -> Void = { $0.stopInputs() }
    }
    var inputs = Inputs()
    private enum InputError: Error { case noInput, noDisplay }

    static func tapFrames(rate: Double, channels: AVAudioChannelCount) throws -> AVAudioFrameCount {
        // AVAudioNode accepts taps of 100 to 400 ms. The hardware rate can change with the input.
        let frames = ceil(rate / 10)
        guard let count = AVAudioFrameCount(exactly:frames), count > 0, channels > 0 else { throw InputError.noInput }
        return count
    }

    // A single owner for the microphone in both modes. ScreenCaptureKit only gets Mac audio.
    private func startMic() throws {
        guard let lane = lanes[.microphone] else { throw InputError.noInput }
        let mic = AVAudioEngine()
        let node = mic.inputNode
        let hardware = node.inputFormat(forBus:0)
        let frames = try Self.tapFrames(rate:hardware.sampleRate,channels:hardware.channelCount)
        node.installTap(onBus:0,bufferSize:frames,format:nil) { buffer,_ in lane.feed(buffer) }
        engine = mic
        try mic.start()
    }

    private func startMac() async throws {
        let token = run
        // This one request handles the first system recording consent. Do not pre-request it separately.
        let content = try await SCShareableContent.excludingDesktopWindows(true,onScreenWindowsOnly:true)
        guard token == run, let lane = lanes[.system] else { throw CancellationError() }
        guard let display = content.displays.first else { throw InputError.noDisplay }
        let sink = CaptureOutput(lane) { [weak self] in
            DispatchQueue.main.async {
                guard let self, self.run == token else { return }
                self.fail("Mac audio stopped. Check the output device and restart listening.")
            }
        }
        output = sink
        let filter = SCContentFilter(display:display,excludingWindows:[])
        let capture = SCStream(filter:filter,configuration:configuration(.system),delegate:sink)
        let queue = DispatchQueue(label:"Counterexample.Audio")
        try capture.addStreamOutput(sink,type:.audio,sampleHandlerQueue:queue)
        stream = capture
        try await capture.startCapture()
        if token != run { try? await capture.stopCapture() }
    }

    @discardableResult
    func start(_ selected: AudioSource) -> Task<Void,Never>? {
        guard status == nil else { return nil }
        problem = nil
        starting = true
        status = "Starting…"
        let token = UUID()
        run = token
        return Task {
            guard token == run else { return }
            if selected != .system {
                let allowed: Bool
                switch inputs.microphoneStatus() {
                case .authorized: allowed = true
                case .notDetermined: allowed = await inputs.requestMicrophone()
                case .restricted: return fail("Microphone access is restricted on this Mac. Choose Mac audio.")
                default: allowed = false
                }
                guard token == run else { return }
                guard allowed else {
                    return fail("Check Microphone access for Counterexample in System Settings. If already allowed, quit and reopen the app or choose Mac audio.")
                }
            }
            var stage = "speech"
            var message = "Couldn’t start on-device US English transcription. Check installed speech models or try a single input."
            do {
                try await inputs.prepare(self,selected)
                guard token == run else { return }
                if selected != .microphone {
                    stage = "system"
                    message = "Couldn’t start Mac audio. Check the output device or try Microphone."
                    try await inputs.startMac(self)
                    guard token == run else { return }
                }
                if selected != .system {
                    stage = "mic"
                    message = "Couldn’t start the microphone. Check Sound → Input in System Settings or choose Mac audio."
                    try inputs.startMic(self)
                }
                guard token == run else { return }
                starting = false
                status = selected.rawValue
            } catch {
                guard token == run else { return }
                Logger(subsystem:"local.counterexample.meetings",category:"audio")
                    .error("Start failed at \(stage,privacy:.public) code=\((error as NSError).code,privacy:.public)")
                if case InputError.noDisplay = error { return fail("No display for Mac audio.") }
                if (error as NSError).domain == SCStreamErrorDomain,
                   (error as NSError).code == SCStreamError.Code.userDeclined.rawValue {
                    return fail("Check Screen & System Audio Recording for Counterexample in System Settings. If already allowed, quit and reopen the app or choose Microphone.")
                }
                fail(message)
            }
        }
    }

    private func stopInputs() {
        if let stream { Task { try? await stream.stopCapture() } }
        stream = nil
        output = nil
        engine?.inputNode.removeTap(onBus:0)
        engine?.stop()
        engine = nil
    }

    func stop(keepLast: Bool = true) {
        run = UUID()
        starting = false
        inputs.stop(self)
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
