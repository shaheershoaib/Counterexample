import XCTest
@testable import Engine

final class DetectionTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1800000000)
    func testZoomMeetingHelpers() {
        let desktop = AudioActivity(bundle:"us.zoom.xos",input:true,output:false)
        let phone = AudioActivity(bundle:"us.zoom.ZoomPhone",input:false,output:true)
        XCTAssertNil(AudioActivity.call(in:[phone]))
        XCTAssertEqual(AudioActivity.call(in:[desktop,phone]),"Zoom")
        XCTAssertNil(AudioActivity.call(in:[.init(bundle:"us.zoom.xos",input:false,output:true)]))
        XCTAssertNil(AudioActivity.call(in:[.init(bundle:"us.zoom.caphost",input:false,output:true)]))
        for helper in ["us.zoom.ZoomMeeting","us.zoom.ZoomHybridConf"] {
            XCTAssertNil(AudioActivity.call(in:[.init(bundle:helper,input:false,output:false)]))
            let signal = AudioActivity.call(in:[.init(bundle:helper,input:false,output:true)])
            var detector = CallDetector()
            XCTAssertNil(detector.sample(signal,at:now))
            XCTAssertEqual(detector.sample(signal,at:now.addingTimeInterval(3)),.started("Zoom"))
            XCTAssertNil(detector.sample(signal,at:now.addingTimeInterval(6)))
        }
    }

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

    func testClientFamiliesNeverShareUnrelatedActivity() {
        for (mic, out, expected) in [
            ("com.tinyspeck.slackmacgap.helper","com.tinyspeck.slackmacgap","Slack"),
            ("com.microsoft.teams2.helper","com.microsoft.teams2.modulehost","Teams"),
            ("com.microsoft.teams.helper","com.microsoft.teams","Teams"),
            ("com.apple.FaceTime","com.apple.FaceTime","FaceTime"),
            ("com.cisco.WebexMeetingsApp","Cisco-Systems.Spark","Webex"),
            ("com.apple.Safari","com.apple.WebKit.GPU","Safari"),
            ("com.microsoft.edgemac.helper","com.microsoft.edgemac","Edge"),
            ("org.mozilla.firefox","org.mozilla.firefox","Firefox"),
            ("com.brave.browser.helper","com.brave.browser","Brave"),
            ("company.thebrowser.browser","company.thebrowser.browser.helper","Arc")
        ] {
            let input = AudioActivity(bundle:mic,input:true,output:false)
            let output = AudioActivity(bundle:out,input:false,output:true)
            XCTAssertNil(AudioActivity.call(in:[input,.init(bundle:"com.google.Chrome",input:false,output:true)]))
            XCTAssertNil(AudioActivity.call(in:[output]))
            let signal = AudioActivity.call(in:[input,output])
            var detector = CallDetector()
            XCTAssertNil(detector.sample(signal,at:now))
            XCTAssertEqual(detector.sample(signal,at:now.addingTimeInterval(3)),.started(expected))
            XCTAssertNil(detector.sample(signal,at:now.addingTimeInterval(6)))
        }
    }

    func testUnknownCallsRequireDuplexInASingleRegularApp() {
        let process = AudioActivity(bundle:"com.example.calls",input:true,output:true,appName:"Other Calls")
        XCTAssertEqual(AudioActivity.call(in:[process]),"Other Calls")
        XCTAssertNil(AudioActivity.call(in:[
            .init(bundle:"com.example.calls",input:true,output:false,appName:"Other Calls"),
            .init(bundle:"com.example.calls",input:false,output:true,appName:"Other Calls")
        ]))
        for bundle in ["local.counterexample.meetings","com.apple.audio.coreaudiod","com.obsproject.obs"] {
            XCTAssertNil(AudioActivity.call(in:[.init(bundle:bundle,input:true,output:true,appName:"Other")]))
        }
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
