import AVFoundation
import ScreenCaptureKit
import XCTest
@testable import Counterexample

final class ListeningTests: XCTestCase {
    @MainActor private final class FakeCapture {
        var authorization: AVAuthorizationStatus = .authorized
        var allow = true
        var inputRate = 48_000.0
        var macError: Error?
        var calls = [String]()
        var active = Set<AudioSource>()

        func inputs() -> Listening.Inputs {
            Listening.Inputs(
                microphoneStatus:{ self.calls.append("status"); return self.authorization },
                requestMicrophone:{ self.calls.append("request"); return self.allow },
                prepare:{ _,_ in self.calls.append("prepare") },
                startMac:{ _ in
                    self.calls.append("Mac")
                    if let error = self.macError { throw error }
                    self.active.insert(.system)
                },
                startMic:{ _ in
                    self.calls.append("mic")
                    _ = try Listening.tapFrames(rate:self.inputRate,channels:1)
                    self.active.insert(.microphone)
                },
                stop:{ _ in self.active.removeAll() })
        }
    }

    @MainActor func testBothUsesOneAuthorizedMicAndOneMacStream() async throws {
        let fake = FakeCapture(), desk = Desk()
        desk.audio.inputs = fake.inputs()
        desk.holdContext = true
        desk.retaining = false
        desk.routeAudio(.both)
        let start = desk.audio.start(.both)
        desk.audio.start(.both)
        await start?.value
        XCTAssertEqual(fake.calls,["status","prepare","Mac","mic"])
        XCTAssertEqual(fake.active,[.microphone,.system])
        XCTAssertEqual(desk.audio.status,"Both")
        let mic = desk.audio.receiver(.both,source:.microphone)
        let mac = desk.audio.receiver(.both,source:.system)
        mic("Friday",true,nil)
        mac("Monday",true,nil)
        desk.audio.stop()
        mac("After stopping",true,nil)
        XCTAssertEqual(desk.meeting.history,["Friday","Monday"])
        XCTAssertEqual(desk.meeting.turns.map(\.speaker),[.you,.others])
        XCTAssertTrue(fake.active.isEmpty)
    }

    @MainActor func testBothWithholdsTurnsUntilAllInputsStart() async throws {
        let fake = FakeCapture(), desk = Desk()
        desk.holdContext = true
        desk.retaining = false
        let listener = desk.audio
        listener.inputs = fake.inputs()
        var mac: ((String,Bool,Int?) -> Void)?
        listener.inputs.startMac = { audio in
            fake.active.insert(.system)
            mac = audio.receiver(.both,source:.system)
            mac?("Early final",true,nil)
            mac?("Early partial",false,nil)
            XCTAssertTrue(audio.partial.isEmpty)
        }
        listener.inputs.startMic = { audio in
            let mic = audio.receiver(.both,source:.microphone)
            mic("Mic starting",true,nil)
            mic("Mic partial",false,nil)
            XCTAssertTrue(audio.partial.isEmpty)
            throw NSError(domain:"Test",code:1)
        }
        desk.routeAudio(.both)
        await listener.start(.both)?.value
        XCTAssertTrue(fake.active.isEmpty)
        XCTAssertNil(listener.status)
        XCTAssertTrue(desk.meeting.turns.isEmpty)
        let stale = mac
        listener.inputs.startMic = fake.inputs().startMic
        desk.routeAudio(.both)
        await listener.start(.both)?.value
        stale?("Stale final",true,nil)
        mac?("After startup",true,nil)
        listener.stop()
        XCTAssertEqual(desk.meeting.history,["After startup"])
    }

    @MainActor func testMicConsentRequestedOnlyWhenUndecidedAndNeeded() async throws {
        for status in [AVAuthorizationStatus.denied,.restricted,.notDetermined] {
            let fake = FakeCapture(), listener = Listening()
            fake.authorization = status
            fake.allow = false
            listener.inputs = fake.inputs()
            await listener.start(.both)?.value
            XCTAssertEqual(fake.calls,status == .notDetermined ? ["status","request"] : ["status"])
            XCTAssertNil(listener.status)
            XCTAssertTrue(fake.active.isEmpty)
            XCTAssertTrue(listener.problem?.localizedCaseInsensitiveContains("microphone") == true)
            fake.calls.removeAll()
            await listener.start(.system)?.value
            XCTAssertEqual(fake.calls,["prepare","Mac"])
            XCTAssertEqual(fake.active,[.system])
            XCTAssertNil(listener.problem)
            listener.stop()
        }
        let fake = FakeCapture(), listener = Listening()
        fake.authorization = .notDetermined
        listener.inputs = fake.inputs()
        await listener.start(.microphone)?.value
        XCTAssertEqual(fake.calls,["status","request","prepare","mic"])
        XCTAssertEqual(fake.active,[.microphone])
        listener.stop()
    }

    @MainActor func testUnusableInputAndSystemFailuresUnwindBeforeRetry() async throws {
        let fake = FakeCapture(), listener = Listening()
        listener.inputs = fake.inputs()
        fake.inputRate = 0
        await listener.start(.both)?.value
        XCTAssertNil(listener.status)
        XCTAssertTrue(fake.active.isEmpty)
        XCTAssertTrue(listener.problem?.contains("Sound") == true)
        XCTAssertThrowsError(try Listening.tapFrames(rate:48000,channels:0))
        XCTAssertThrowsError(try Listening.tapFrames(rate:.infinity,channels:1))
        XCTAssertEqual(try Listening.tapFrames(rate:48000,channels:1),4800)
        XCTAssertEqual(try Listening.tapFrames(rate:44100,channels:2),4410)
        XCTAssertEqual(try Listening.tapFrames(rate:16000,channels:1),1600)
        fake.inputRate = 48_000
        for code in [SCStreamError.Code.userDeclined,.failedToStartAudioCapture] {
            fake.calls.removeAll()
            fake.macError = NSError(domain:SCStreamErrorDomain,code:code.rawValue)
            await listener.start(.both)?.value
            XCTAssertEqual(fake.calls,["status","prepare","Mac"])
            XCTAssertNil(listener.status)
            XCTAssertTrue(fake.active.isEmpty)
            XCTAssertEqual(listener.problem?.contains("Recording"),code == .userDeclined)
        }
        fake.macError = nil
        await listener.start(.both)?.value
        XCTAssertEqual(fake.active,[.system,.microphone])
        XCTAssertNil(listener.problem)
        listener.stop()
    }

    @MainActor func testMacRetryWaitsForStopAndOnlyStartsCurrentAttempt() async throws {
        let listener = Listening(), fake = FakeCapture()
        listener.inputs = fake.inputs()
        var closing: CheckedContinuation<Void,Never>?
        listener.inputs.startMac = { audio in
            try await audio.openMac(start:{},stop:{ await withCheckedContinuation { closing = $0 } })
        }
        await listener.start(.system)?.value
        listener.stop()
        for _ in 0..<50 where closing == nil { await Task.yield() }
        let pending = try XCTUnwrap(closing)
        listener.inputs = fake.inputs()
        fake.calls.removeAll()
        let cancelled = listener.start(.both)
        try await Task.sleep(for:.milliseconds(30))
        XCTAssertFalse(fake.calls.contains("Mac"))
        XCTAssertFalse(fake.calls.contains("mic"))
        listener.stop()
        let current = listener.start(.both)
        try await Task.sleep(for:.milliseconds(30))
        XCTAssertFalse(fake.calls.contains("Mac"))
        pending.resume()
        await current?.value
        await cancelled?.value
        XCTAssertEqual(listener.status,"Both")
        XCTAssertEqual(fake.calls.filter { ["Mac","mic","request"].contains($0) },["Mac","mic"])
        listener.stop()
    }

    @MainActor func testLateStartedStreamMustFinishStoppingBeforeRetry() async throws {
        let listener = Listening(), fake = FakeCapture()
        listener.inputs = fake.inputs()
        var starting: CheckedContinuation<Void,Never>?
        var closing: CheckedContinuation<Void,Never>?
        listener.inputs.startMac = { audio in
            try await audio.openMac(start:{ await withCheckedContinuation { starting = $0 } },
                                    stop:{ await withCheckedContinuation { closing = $0 } })
        }
        let first = listener.start(.both)
        for _ in 0..<50 where starting == nil { await Task.yield() }
        listener.stop()
        listener.inputs = fake.inputs()
        let retry = listener.start(.system)
        try XCTUnwrap(starting).resume()
        await first?.value
        for _ in 0..<50 where closing == nil { await Task.yield() }
        XCTAssertTrue(fake.active.isEmpty)
        try XCTUnwrap(closing).resume()
        await retry?.value
        XCTAssertEqual(fake.active,[.system])
        listener.stop()
    }

    @MainActor func testDelegateStopDuringStartupAllowsRetryBeforeOldStartReturns() async throws {
        for lateError in [false,true] {
            let listener = Listening()
            listener.inputs = FakeCapture().inputs()
            let denied = NSError(domain:SCStreamErrorDomain,code:SCStreamError.Code.userDeclined.rawValue)
            var starting: CheckedContinuation<Void,Error>?
            var stops: [String] = []
            listener.inputs.startMac = { audio in
                try await audio.openMac(start:{ try await withCheckedThrowingContinuation { starting = $0 } },
                                        stop:{ stops.append("old"); throw denied })
            }
            let first = listener.start(.system)
            for _ in 0..<50 where starting == nil { await Task.yield() }
            let pending = try XCTUnwrap(starting)
            listener.macDisconnected()(denied)
            for _ in 0..<50 where listener.status != nil { await Task.yield() }
            XCTAssertTrue(listener.problem?.contains("Recording") == true)

            listener.inputs.startMac = { audio in
                try await audio.openMac(start:{},stop:{ stops.append("current") })
            }
            await listener.start(.both)?.value
            XCTAssertEqual(listener.status,"Both")
            if lateError { pending.resume(throwing:denied) } else { pending.resume() }
            await first?.value
            XCTAssertEqual(listener.status,"Both")
            XCTAssertNil(listener.problem)
            listener.stop()
            for _ in 0..<50 where stops.isEmpty { await Task.yield() }
            XCTAssertEqual(stops,["current"])
        }
    }

    @MainActor func testFailedMacStopIsVisibleEvenWithoutRetry() async throws {
        let listener = Listening()
        listener.inputs = FakeCapture().inputs()
        listener.inputs.startMac = { audio in
            try await audio.openMac(start:{},stop:{ throw NSError(domain:"Test",code:1) })
        }
        await listener.start(.system)?.value
        listener.stop()
        for _ in 0..<50 where listener.problem == nil { await Task.yield() }
        XCTAssertTrue(listener.problem?.contains("Quit and reopen") == true)
        XCTAssertNil(listener.status)
    }

    @MainActor func testHungOrFailedMacStopCannotStartLate() async throws {
        for hang in [false,true] {
            let listener = Listening(), fake = FakeCapture()
            listener.inputs = fake.inputs()
            var closing: CheckedContinuation<Void,Never>?
            listener.inputs.startMac = { audio in
                try await audio.openMac(start:{},stop:{
                    if hang { await withCheckedContinuation { closing = $0 } }
                    else { throw NSError(domain:"Test",code:1) }
                })
            }
            await listener.start(.system)?.value
            listener.stop()
            listener.inputs = fake.inputs()
            fake.authorization = .notDetermined
            fake.calls.removeAll()
            await listener.start(.both)?.value
            XCTAssertTrue(listener.problem?.contains(hang ? "still closing" : "Quit and reopen") == true)
            XCTAssertNil(listener.status)
            if hang { try XCTUnwrap(closing).resume() }
            try await Task.sleep(for:.milliseconds(30))
            XCTAssertTrue(fake.calls.isEmpty)
            XCTAssertTrue(fake.active.isEmpty)
            if hang {
                await listener.start(.system)?.value
                XCTAssertEqual(fake.active,[.system])
                listener.stop()
            }
        }
    }

    @MainActor func testDelegateDenialIsDistinctFromDeviceFailureAndStaleErrorsAreIgnored() async throws {
        let listener = Listening(), fake = FakeCapture()
        listener.inputs = fake.inputs()
        let denied = SCStreamError.Code.userDeclined.rawValue
        for (domain,code) in [(SCStreamErrorDomain,denied),("Other",denied),
                              (SCStreamErrorDomain,SCStreamError.Code.failedToStartAudioCapture.rawValue)] {
            await listener.start(.both)?.value
            let disconnected = listener.macDisconnected()
            let error = NSError(domain:domain,code:code,userInfo:[NSLocalizedDescriptionKey:"sensitive-marker"])
            disconnected(error)
            for _ in 0..<50 where listener.status != nil { await Task.yield() }
            XCTAssertNil(listener.status)
            let message = try XCTUnwrap(listener.problem)
            XCTAssertEqual(message.contains("Recording"),domain == SCStreamErrorDomain && code == denied)
            XCTAssertFalse(message.contains("sensitive-marker"))
            await listener.start(.system)?.value
            disconnected(error)
            try await Task.sleep(for:.milliseconds(10))
            XCTAssertEqual(listener.status,"Mac audio")
            XCTAssertNil(listener.problem)
            listener.stop()
        }
    }

    @MainActor func testStopDuringConsentCannotStartEitherCapture() async throws {
        let fake = FakeCapture(), listener = Listening()
        listener.inputs = fake.inputs()
        fake.authorization = .notDetermined
        var waiting: CheckedContinuation<Bool,Never>?
        listener.inputs.requestMicrophone = { await withCheckedContinuation { waiting = $0 } }
        let request = listener.start(.both)
        for _ in 0..<50 where waiting == nil { await Task.yield() }
        listener.stop()
        try XCTUnwrap(waiting).resume(returning:true)
        await request?.value
        XCTAssertEqual(fake.calls,["status"])
        XCTAssertTrue(fake.active.isEmpty)
        XCTAssertNil(listener.status)
        XCTAssertNil(listener.problem)
    }

    @MainActor func testLateMacStartCannotAddAMicOrInterruptARetry() async throws {
        let fake = FakeCapture(), listener = Listening()
        listener.inputs = fake.inputs()
        var waiting: CheckedContinuation<Void,Never>?
        listener.inputs.startMac = { _ in await withCheckedContinuation { waiting = $0 } }
        let first = listener.start(.both)
        for _ in 0..<50 where waiting == nil { await Task.yield() }
        listener.stop()
        listener.inputs = fake.inputs()
        await listener.start(.system)?.value
        try XCTUnwrap(waiting).resume()
        await first?.value
        XCTAssertEqual(listener.status,"Mac audio")
        XCTAssertEqual(fake.active,[.system])
        XCTAssertNil(listener.problem)
        listener.stop()
    }

    @MainActor func testCaptureWiringAndStop() {
        let desk = Desk()
        let config = desk.audio.configuration(.both)
        XCTAssertTrue(config.capturesAudio)
        XCTAssertFalse(config.captureMicrophone,"Both must use only one microphone owner")
        XCTAssertFalse(desk.audio.configuration(.system).captureMicrophone)
        desk.holdContext = true
        desk.routeAudio(.both)
        let mac = desk.audio.receiver(.both,source:.system)
        let mic = desk.audio.receiver(.both,source:.microphone)
        mic("Which field is wrong?",true,nil)
        XCTAssertNil(desk.meeting.cue)
        mac("Which field is wrong?",true,0)
        XCTAssertEqual(desk.meeting.cueTurn?.voice,1)
        desk.assign(desk.current.id,turn:desk.meeting.turns[1].id,voice:nil)
        mac("Another participant",true,7)
        mac("Same person again",true,0)
        mic("Final thought",false,nil)
        mac("Last reply",false,nil)
        XCTAssertTrue(desk.audio.partial.contains("Final thought"))
        desk.audio.stop()
        mac("Late result",true,0)
        XCTAssertEqual(desk.meeting.turns.prefix(4).map(\.voice),[nil,nil,2,1])
        XCTAssertEqual(desk.meeting.turns.first?.speaker,.you)
        XCTAssertEqual(desk.meeting.turns[1].speaker,.others)
        XCTAssertEqual(Set(desk.meeting.history.suffix(2)),["Final thought","Last reply"])
        XCTAssertEqual(desk.meeting.turns.count,6)
        desk.routeAudio(.microphone)
        desk.audio.receiver(.microphone,source:.microphone)("In the room",true,0)
        XCTAssertEqual(desk.meeting.turns.last?.speaker,.room)
        XCTAssertEqual(desk.meeting.turns.last?.voice,3)
    }

    @MainActor func testSelectionAndStop() {
        let desk = Desk()
        XCTAssertEqual(desk.input, .both)
        XCTAssertEqual(desk.input.channels, [.microphone, .system])
        XCTAssertEqual(AudioSource.microphone.channels, [.microphone])
        XCTAssertEqual(AudioSource.system.channels, [.system])
        XCTAssertNil(desk.audio.status)
        desk.audio.stop()
        XCTAssertTrue(desk.audio.partial.isEmpty)
    }

    @MainActor func testReturningSpeakerOnSingleStream() async throws {
        guard let folder = ProcessInfo.processInfo.environment["SYNTHETIC_VOICES"] else { return }
        let listener = Listening()
        let url = URL(fileURLWithPath:FileManager.default.currentDirectoryPath + "/.build/Speakers.mlmodelc")
        var heard: [(String,Int?)] = []
        listener.onTurn = { _,text,id in heard.append((text.lowercased(),id)) }
        try await listener.prepare(.system,modelURL:url)
        let lane = try XCTUnwrap(listener.lanes[.system])
        for file in ["one","two","three"] {
            let input = try AVAudioFile(forReading: URL(fileURLWithPath:folder + "/" + file + ".aiff"))
            let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat:input.processingFormat,frameCapacity:AVAudioFrameCount(input.length)))
            try input.read(into:pcm)
            func stream(_ source: AVAudioPCMBuffer) async throws {
                let channel = source.floatChannelData![0]
                for start in stride(from:0,to:Int(source.frameLength),by:441) {
                    let n = min(441,Int(source.frameLength)-start)
                    let part = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat:source.format,frameCapacity:AVAudioFrameCount(n)))
                    part.frameLength = part.frameCapacity
                    part.floatChannelData![0].update(from:channel+start,count:n)
                    lane.feed(part)
                    try await Task.sleep(for:.milliseconds(6))
                }
            }
            try await stream(pcm)
            let gap = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat:input.processingFormat,frameCapacity:33075))
            gap.frameLength = gap.frameCapacity
            gap.floatChannelData![0].initialize(repeating:0,count:Int(gap.frameLength))
            try await stream(gap)
        }
        print("FIXTURE before finalize:",heard)
        XCTAssertGreaterThanOrEqual(heard.count,2)
        try await lane.finish()
        listener.stop()
        print("FIXTURE returning voices:",heard)
        let first = try XCTUnwrap(heard.first { $0.0.contains("friday") }?.1)
        let second = try XCTUnwrap(heard.first { $0.0.contains("monday") }?.1)
        let third = try XCTUnwrap(heard.first { $0.0.contains("address") }?.1)
        XCTAssertEqual(first,third)
        XCTAssertNotEqual(first,second)
    }

    @MainActor func testTwoGeneratedVoicesWhenRequested() async throws {
        guard let folder = ProcessInfo.processInfo.environment["SYNTHETIC_VOICES"] else { return }
        let listener = Listening()
        var turns: [(AudioSource,String)] = []
        listener.onTurn = { source, text, _ in turns.append((source,text)) }
        try await listener.prepare(.both)
        XCTAssertEqual(listener.lanes.count,2)
        for (source, file) in [(AudioSource.microphone,"one"),(.system,"two")] {
            let input = try AVAudioFile(forReading: URL(fileURLWithPath:folder + "/" + file + ".aiff"))
            let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat:input.processingFormat,frameCapacity:AVAudioFrameCount(input.length)))
            try input.read(into:pcm)
            try XCTUnwrap(listener.lanes[source]).feed(pcm)
        }
        for lane in listener.lanes.values { try await lane.finish() }
        listener.stop()
        let mine = turns.filter { $0.0 == .microphone }.map(\.1).joined(separator:" ").lowercased()
        let theirs = turns.filter { $0.0 == .system }.map(\.1).joined(separator:" ").lowercased()
        print("FIXTURE mic:",mine,"system:",theirs)
        XCTAssertTrue(mine.contains("friday"))
        XCTAssertTrue(theirs.contains("monday"))
        XCTAssertFalse(mine.contains("monday") || theirs.contains("friday"))
        XCTAssertTrue(listener.lanes.isEmpty)
        XCTAssertNil(listener.status)
    }
}
