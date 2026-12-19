import AVFoundation
import XCTest
@testable import Counterexample

final class ListeningTests: XCTestCase {
    @MainActor func testCaptureWiringAndStop() {
        let desk = Desk()
        let config = desk.audio.configuration(.both)
        XCTAssertTrue(config.capturesAudio && config.captureMicrophone)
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
