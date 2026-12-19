import XCTest
@testable import Engine

final class MeetingTests: XCTestCase {
    func testGranolaReplayIsBlind() throws {
        var m = Meeting()
        m.coach.add("The downstream export has an override for imports.", source: "Later")
        m.queue("Meeting Title: Demo\nDate: Nov 1\nTranscript:\n**Guest:**\u{2028}Are we pulling the wrong field?\n**Host:**\u{2028}I did confirm the downstream export is correct.")
        XCTAssertEqual(m.history, [])
        m.advance()
        XCTAssertEqual(m.history, ["Guest: Are we pulling the wrong field?"])
        XCTAssertTrue(try XCTUnwrap(m.cue).hits.isEmpty)
        XCTAssertEqual(m.pending.count, 1)
        m.advance()
        XCTAssertNil(m.cue)
        XCTAssertEqual(m.history.count, 2)
    }
    func testDismissAndReset() throws {
        var m = Meeting()
        m.coach.add("Commissions include approved sales.", source: "Commission")
        m.hear("Why is the commissions total wrong?")
        let q = try XCTUnwrap(m.cue).question
        m.save(q)
        m.save(q)
        m.dismiss()
        m.hear("Why is the commissions total wrong?")
        XCTAssertNil(m.cue)
        XCTAssertEqual(m.saved,[q])
        m.hear("The portal permissions are too broad.",force:true)
        XCTAssertNotNil(m.cue)
        m = Meeting()
        XCTAssertTrue(m.saved.isEmpty && m.history.isEmpty && m.coach.items.isEmpty && m.cue == nil)
    }
    func testRecheckDoesNotLoseOriginalObjection() throws {
        var m = Meeting()
        m.hear("Are we pulling the wrong mailing address field?")
        m.hear("Okay, just a second.")
        m.coach.add("Mailing address is taken from Billing.", source:"Mapping")
        m.reconsider()
        let cue = try XCTUnwrap(m.cue)
        XCTAssertEqual(cue.kind, "Field mapping")
        XCTAssertEqual(cue.hits.first?.source, "Mapping")
        XCTAssertTrue(cue.trigger.hasPrefix("Are we pulling"))
    }
    func testQuestionAndAnswerStayWithTheOriginalEstimate() throws {
        var m = Meeting()
        let claim = "The prototype UI took four hours so it should be that fast on real apps."
        m.hear(claim,speaker:.others)
        let initial = try XCTUnwrap(m.cue)
        m.hear(initial.question,speaker:.you)
        XCTAssertNil(m.cue)
        m.hear("One second.")
        m.hear("Let me check.")
        m.hear("Oh, I did this on the prototype environment.")
        let follow = try XCTUnwrap(m.cue)
        XCTAssertEqual(follow.kind,"Follow-up")
        XCTAssertNotEqual(follow.question,initial.question)
        XCTAssertTrue(follow.question.contains("production"))
        m.hear(follow.question,speaker:.typed)
        m.hear("We tested the same real API, permissions and existing records in production and CI passed.")
        XCTAssertNil(m.cue)
        m.hear("Are we using the wrong email field?")
        XCTAssertEqual(m.cue?.kind,"Field mapping")
    }

    func testFollowUpReflectsExactlyWhatWasEstablished() throws {
        var m = Meeting()
        m.hear("The prototype UI took four hours so real apps should be that fast.")
        m.asked(try XCTUnwrap(m.cue?.question))
        m.hear("We used the existing endpoint and the real API.")
        XCTAssertTrue(m.cue?.question.contains("CI") == true)
        XCTAssertFalse(m.cue?.question.contains("new or modified") == true)
        m.asked(try XCTUnwrap(m.cue?.question))
        m.hear("Permissions and existing records were tested in production and CI passed.")
        XCTAssertTrue(m.exchange?.resolved == true)
        XCTAssertNil(m.cue)
        m.reconsider()
        XCTAssertNil(m.cue)
        m.dismiss()
        XCTAssertNil(m.exchange)
    }

    func testDeclinedCheckIsNotProof() throws {
        var m = Meeting()
        m.hear("The UI in the prototype took 4 hours so production should be quick.")
        m.asked(try XCTUnwrap(m.cue?.question))
        m.hear("We have not tested the real API, permissions or existing records.")
        XCTAssertFalse(try XCTUnwrap(m.exchange).resolved)
        XCTAssertTrue(m.exchange?.explanation.contains("CI") == true)
    }

    func testEvidenceNarrowsTheUnresolvedWork() throws {
        var m = Meeting()
        m.hear("The prototype UI took four hours so real apps should be that fast.")
        m.asked(try XCTUnwrap(m.cue?.question))
        m.hear("We tested the real API, permissions and existing records in production.")
        XCTAssertTrue(try XCTUnwrap(m.cue?.question).contains("CI"))
        m.hear("CI failed on this branch.")
        XCTAssertFalse(try XCTUnwrap(m.exchange).resolved)
        m.hear("CI passed after we fixed the test.")
        XCTAssertTrue(try XCTUnwrap(m.exchange).resolved)
    }

    func testIncompleteRepliesCannotBeJoinedIntoProof() throws {
        var m = Meeting()
        m.hear("The prototype UI took four hours so real apps should be that fast.")
        m.hear("It was prototype UI only.")
        XCTAssertFalse(try XCTUnwrap(m.exchange).resolved)
        m.hear("We didn't test the real API.")
        m.hear("Permissions and existing records were tested and CI passed.")
        XCTAssertFalse(try XCTUnwrap(m.exchange).resolved)
        XCTAssertTrue(m.cue?.question.contains("endpoint") == true || m.exchange?.explanation.contains("endpoint") == true)
    }

    func testMaximumSourceSet() {
        var coach = Coach()
        coach.add((0..<12000).map { "Sales order \($0) maps to the expected invoice number." }.joined(separator:"\n"), source:"Sample")
        let start = Date()
        let result = coach.suggest("Why is the sales order invoice number wrong?")
        print("12000 matching lines, ranking in \(Date().timeIntervalSince(start)*1000) ms")
        XCTAssertEqual(result?.hits.count, 3)
    }
    func testRankingBudget() throws {
        var coach = Coach()
        for i in 0..<1000 { coach.add("Commissions for delivery team \(i) use gross sales.", source: "Finance") }
        coach.add("Net bookings are counted at arrival.", source:"Bookings")
        let start = Date()
        let cue = coach.suggest("Why is the total for net bookings wrong?")
        let elapsed = Date().timeIntervalSince(start) * 1000
        print("1001 passages, ranking in \(elapsed) ms")
        XCTAssertEqual(cue?.hits.first?.source, "Bookings")
        XCTAssertLessThan(elapsed, 150)
    }
}
