import XCTest
@testable import Engine

final class DetectionTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1800000000)
    func testSustainedActivityAndDropout() {
        var call = CallDetector()
        XCTAssertNil(call.sample(nil, at: now))
        XCTAssertNil(call.sample("Zoom", at: now))
        XCTAssertEqual(call.sample("Zoom", at: now.addingTimeInterval(3)), .started("Zoom"))
        XCTAssertNil(call.sample(nil, at: now.addingTimeInterval(6)))
        XCTAssertNil(call.sample("Zoom", at: now.addingTimeInterval(20)))
        XCTAssertNil(call.sample(nil, at: now.addingTimeInterval(49)))
        XCTAssertEqual(call.sample(nil, at: now.addingTimeInterval(61)), .ended)
        XCTAssertNil(call.sample(nil, at: now.addingTimeInterval(70)))
    }

    func testBrowserHelpersNeedBothDirections() {
        let mic = AudioActivity(bundle: "com.google.Chrome.helper", input: true, output: false)
        let out = AudioActivity(bundle: "com.google.Chrome", input: false, output: true)
        XCTAssertNil(AudioActivity.call(in: [mic]))
        XCTAssertNil(AudioActivity.call(in: [out]))
        XCTAssertEqual(AudioActivity.call(in: [out,mic]), "Chrome")
        XCTAssertNil(AudioActivity.call(in: [.init(bundle:"us.zoom.xos", input:false, output:false)]))
        XCTAssertNil(AudioActivity.call(in: [.init(bundle:"com.google.Chromed", input:true, output:true)]))
        XCTAssertNil(AudioActivity.call(in: [.init(bundle:"local.counterexample.meetings", input:true, output:true)]))
    }

    func testAmbiguityAndTimeBoundaries() {
        let first = Appointment(title:"Northstar",start:now,end:now.addingTimeInterval(300))
        let second = Appointment(title:"Alder",start:now.addingTimeInterval(150),end:now.addingTimeInterval(600))
        let events = [first,second]
        XCTAssertEqual(Appointment.current(events, at:now), [first])
        XCTAssertEqual(Appointment.current(events, at:now.addingTimeInterval(160)).count, 2)
        XCTAssertEqual(Appointment.current(events, at:now.addingTimeInterval(300)), [second])
        XCTAssertTrue(Appointment.current(events, at:now.addingTimeInterval(601)).isEmpty)
    }

    func testRejoinAfterGapStartsNewSession() {
        var call = CallDetector()
        _ = call.sample("Zoom",at:now)
        _ = call.sample("Zoom",at:now.addingTimeInterval(3))
        _ = call.sample(nil,at:now.addingTimeInterval(9))
        _ = call.sample("Zoom",at:now.addingTimeInterval(18))
        XCTAssertEqual(call.sample("Zoom",at:now.addingTimeInterval(21)),.started("Zoom"))
    }

    func testDismissAndSwitch() {
        var call = CallDetector()
        _ = call.sample("Zoom", at: now)
        _ = call.sample("Zoom", at: now.addingTimeInterval(3))
        call.ignoreCurrent()
        XCTAssertNil(call.sample("Zoom", at: now.addingTimeInterval(6)))
        XCTAssertNil(call.sample("Teams", at: now.addingTimeInterval(9)))
        XCTAssertEqual(call.sample("Teams", at: now.addingTimeInterval(12)), .started("Teams"))
    }
}
