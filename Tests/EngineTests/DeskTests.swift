import XCTest
import Engine
@testable import Counterexample

final class DeskTests: XCTestCase {
    @MainActor func testTransferDuringSheetSuspendsPreviousMeeting() {
        let desk = Desk(), now = Date()
        desk.client = "Zoom"
        desk.modal = .sources
        desk.project = "example"
        desk.meeting.coach.add("Private note",source:"old")
        _ = desk.detector.sample("Zoom",at:now)
        _ = desk.detector.sample("Zoom",at:now.addingTimeInterval(3))
        desk.observe("Teams",now:now.addingTimeInterval(6))
        desk.observe("Teams",now:now.addingTimeInterval(9))
        XCTAssertNil(desk.client)
        XCTAssertTrue(desk.ended)
        XCTAssertTrue(desk.meeting.coach.items.isEmpty)
    }

    @MainActor func testAmbiguousTitleBlocksInference() {
        let desk = Desk()
        desk.projects = ["northstar","alder"]
        desk.selectEvent(Appointment(title:"Northstar / Alder", start:Date(),end:Date().addingTimeInterval(300),notes:"Internal agenda"))
        XCTAssertTrue(desk.holdContext)
        XCTAssertTrue(desk.foundSources.isEmpty)
    }

    @MainActor func testCaseDifferencesCannotResolveTwoOwners() {
        let desk = Desk()
        desk.repositories = ["owner/hello","elsewhere/HELLO","third/unrelated"]
        XCTAssertTrue(ConnectedSources.unambiguous(desk.origins(for:["hello"])).isEmpty)
    }

    @MainActor func testLaunchIsEmptyAndDoesNotCapture() {
        let desk = Desk()
        XCTAssertFalse(desk.example)
        XCTAssertTrue(desk.readyForDetection)
        XCTAssertNil(desk.audio.status)
        XCTAssertTrue(desk.meeting.history.isEmpty && desk.sourceNames.isEmpty)
        desk.toggleDetection()
        XCTAssertFalse(desk.readyForDetection)
    }

    @MainActor func testDetectionCannotOverwriteManualSessionOrReplay() {
        let desk = Desk()
        desk.holdContext = true
        desk.hear("We always approve refunds automatically.")
        let now = Date()
        desk.observe("Zoom",now:now)
        desk.observe("Zoom",now:now.addingTimeInterval(3))
        XCTAssertNil(desk.client)
        XCTAssertNil(desk.audio.status)
        XCTAssertEqual(desk.meeting.cue?.kind,"Exception")
        desk.reset(sample:true)
        XCTAssertFalse(desk.readyForDetection)
        desk.reset()
        XCTAssertTrue(desk.sourceNames.isEmpty)
        desk.startReplay("Are we pulling the wrong field?\nWe confirmed the mapping.")
        XCTAssertFalse(desk.readyForDetection)
        XCTAssertEqual(desk.meeting.history.count,1)
        XCTAssertTrue(desk.meeting.cue?.hits.isEmpty == true)
    }

    @MainActor func testChangingEvidenceDropsOldResult() async throws {
        let desk = Desk()
        desk.holdContext = true
        desk.hear("Are we pulling the wrong address field?")
        desk.foundSources = [("Sample","Address comes from the delivery field.")]
        desk.rebuild()
        for _ in 0..<100 where desk.indexing { try await Task.sleep(for:.milliseconds(10)) }
        XCTAssertEqual(desk.meeting.cue?.hits.first?.source,"Sample")
        desk.rebuild()
        desk.clearSources()
        try await Task.sleep(for:.milliseconds(40))
        XCTAssertTrue(desk.meeting.cue?.hits.isEmpty == true)
        XCTAssertTrue(desk.sourceNames.isEmpty)
    }
}
