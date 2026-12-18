import XCTest
@testable import Engine

final class OnDeviceTests: XCTestCase {
    func testUntrustedOutput() {
        XCTAssertNil(OnDevice.clean("Try https://example.com?"))
        XCTAssertNil(OnDevice.clean("Should we do this? Or that?"))
        XCTAssertNil(OnDevice.clean("The importer must be incorrect."))
        XCTAssertNil(OnDevice.clean("What is the password?"))
        XCTAssertEqual(OnDevice.clean(" Can we compare one row? "), "Can we compare one row?")
    }

    func testExample() throws {
        let m = Meeting.example()
        let cue = try XCTUnwrap(m.cue)
        XCTAssertEqual(m.pending.count, 3)
        XCTAssertEqual(cue.kind, "Field mapping")
        XCTAssertTrue(cue.hits.contains { $0.text.contains("Arrival Phone") })
        XCTAssertTrue(cue.hits.contains { $0.text.contains("12 flagged") })
    }

    func testLocalModelWhenRequested() async throws {
        guard ProcessInfo.processInfo.environment["CHECK_LOCAL_MODEL"] == "1" else { return }
        let m = Meeting.example()
        let cue = try XCTUnwrap(m.cue)
        let start = Date()
        let question = try await OnDevice.question(cue: cue, context: Array(m.history.dropLast()), mode: .demo)
        print("On-device question in \(Date().timeIntervalSince(start)) s: \(question ?? "none")")
        XCTAssertNotNil(question)
    }
}
