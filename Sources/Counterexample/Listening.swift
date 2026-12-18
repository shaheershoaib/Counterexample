import AVFoundation
import ScreenCaptureKit
import Speech

enum AudioSource: String, CaseIterable {
    case system = "Mac audio"
    case microphone = "Microphone"
}

// The real-time audio callbacks never touch SwiftUI or retain recordings.
private final class AudioPipe: NSObject, SCStreamOutput, SCStreamDelegate {
    private let lock = NSLock()
    private var target: SFSpeechAudioBufferRecognitionRequest?
    var onDisconnect: (() -> Void)?

    func route(to request: SFSpeechAudioBufferRecognitionRequest?) {
        lock.lock()
        target = request
        lock.unlock()
    }

    func accept(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        target?.append(buffer)
        lock.unlock()
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, buffer.isValid, buffer.dataReadiness == .ready else { return }
        lock.lock()
        target?.appendAudioSampleBuffer(buffer)
        lock.unlock()
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { [weak self] in self?.onDisconnect?() }
    }
}

@MainActor
final class Listening: ObservableObject {
    @Published private(set) var status: String?
    @Published private(set) var partial = ""
    @Published var problem: String?
    private var run = UUID()
    private var cycle = UUID()

    private var pipe: AudioPipe?
    private var stream: SCStream?
    private var engine: AVAudioEngine?
    private var recognizer: SFSpeechRecognizer?
    private var recognition: SFSpeechRecognitionTask?
    private var quiet: Task<Void, Never>?
    private var renew: Task<Void, Never>?
    private var consumed = 0
    var onTurn: ((String) -> Void)?

    func start(_ selected: AudioSource) {
        guard status == nil else { return }
        problem = nil

        status = "Starting…"
        let token = UUID()
        run = token
        Task {
            let authorization = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
            }
            guard token == run else { return }
            guard authorization == .authorized else {
                return fail("Allow Speech Recognition for Counterexample in System Settings, or paste a turn.")
            }
            guard let speech = SFSpeechRecognizer(locale: Locale(identifier: "en-US")),
                  speech.isAvailable, speech.supportsOnDeviceRecognition else {
                return fail("On-device US English speech is unavailable. Try again later or paste a turn.")
            }
            recognizer = speech
            let output = AudioPipe()
            pipe = output
            output.onDisconnect = { [weak self] in
                guard let self, self.run == token else { return }
                self.fail("Mac audio stopped. Check System Audio Recording permission and try again.")
            }
            do {
                switch selected {
                case .system:
                    let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
                    guard token == run else { return }
                    guard let display = content.displays.first else { return fail("No available display for Mac audio.") }
                    let config = SCStreamConfiguration()
                    config.capturesAudio = true
                    config.excludesCurrentProcessAudio = true
                    config.sampleRate = 16000
                    config.channelCount = 1
                    config.width = 2
                    config.height = 2
                    config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
                    let filter = SCContentFilter(display: display, excludingWindows: [])
                    let capture = SCStream(filter: filter, configuration: config, delegate: output)
                    try capture.addStreamOutput(output, type: .audio, sampleHandlerQueue: DispatchQueue(label: "Counterexample.Audio"))
                    stream = capture
                    try await capture.startCapture()
                    guard token == run else { try? await capture.stopCapture(); return }
                case .microphone:
                    let allowed = await AVCaptureDevice.requestAccess(for: .audio)
                    guard token == run else { return }
                    guard allowed else { return fail("Allow Microphone access in System Settings, or paste a turn.") }
                    let mic = AVAudioEngine()
                    let node = mic.inputNode
                    let format = node.outputFormat(forBus: 0)
                    guard format.sampleRate > 0 && format.channelCount > 0 else { return fail("No microphone available.") }
                    node.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in output.accept(buffer) }
                    engine = mic
                    try mic.start()
                }
                status = selected.rawValue
                recognize()
            } catch {
                guard token == run else { return }
                fail(selected == .system
                    ? "Mac audio unavailable. Check Screen & System Audio Recording permission, then reopen the app."
                    : "Couldn’t start the microphone. Check the selected audio input.")
            }
        }
    }

    private func recognize() {
        guard let recognizer, let pipe, status != nil else { return }
        let id = UUID()
        cycle = id
        consumed = 0
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.taskHint = .dictation
        pipe.route(to: request)
        recognition = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let words = result?.bestTranscription.formattedString
            let final = result?.isFinal ?? false
            DispatchQueue.main.async {
                guard let self, self.cycle == id else { return }
                if let words {
                    self.partial = words.split(whereSeparator: \.isWhitespace).dropFirst(self.consumed).joined(separator: " ")
                    self.quiet?.cancel()
                    if !self.partial.isEmpty {
                        self.quiet = Task {
                            do { try await Task.sleep(for: .milliseconds(950)) } catch { return }
                            if self.cycle == id { self.flush() }
                        }
                    }
                    if self.partial.count >= 390 { self.flush() }
                }
                if final { self.rotate() }
                else if let error {
                    let problem = error as NSError
                    if problem.domain == "kAFAssistantErrorDomain" && problem.code == 1110 {
                        self.rotate()
                    } else { self.fail("Speech recognition stopped. Check your audio and restart listening.") }
                }
            }
        }
        renew?.cancel()
        renew = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(50)) } catch { return }
            guard let self, self.cycle == id else { return }
            self.rotate()
        }
    }

    private func flush() {
        guard !partial.isEmpty else { return }
        consumed += partial.split(whereSeparator: \.isWhitespace).count
        onTurn?(partial)
        partial = ""
    }

    private func rotate() {
        flush()
        cycle = UUID()
        recognition?.cancel()
        recognize()
    }

    func stop(keepLast: Bool = true) {
        if keepLast { flush() }
        run = UUID()
        cycle = UUID()
        quiet?.cancel()
        renew?.cancel()
        pipe?.route(to: nil)
        pipe?.onDisconnect = nil
        pipe = nil
        recognition?.cancel()
        recognition = nil
        recognizer = nil
        if let stream { Task { try? await stream.stopCapture() } }
        stream = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        status = nil
        partial = ""
        onTurn = nil
    }

    private func fail(_ reason: String) {
        stop()
        problem = reason
    }
}
