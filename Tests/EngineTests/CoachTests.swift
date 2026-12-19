import XCTest
@testable import Engine

final class CoachTests: XCTestCase {
    func testPrototypeLooksForHowTheScreenWorksInLoadedSources() throws {
        var coach = Coach()
        coach.add("The demo form uses mock records and keeps edits in memory.",source:"Forms")
        coach.add("Backup tasks run nightly.",source:"Operations")
        let cue = try XCTUnwrap(coach.suggest("The UI changes took 4 hours on our prototype so production should be that quick."))
        XCTAssertEqual(cue.hits.map(\.source),["Forms"])
        XCTAssertTrue(cue.question.contains("sample records"))
        XCTAssertTrue(try XCTUnwrap(cue.rationale).contains("release"))
        XCTAssertTrue(try XCTUnwrap(coach.suggest("We always approve refunds.")).hits.isEmpty)
    }

    func testPrototypeEstimatesAndDeploymentRisks() throws {
        var coach = Coach()
        coach.add("Prototype order edits use local fixtures.",source:"Demo guide")
        let cue = try XCTUnwrap(coach.suggest("It took four hours to make those edits.",prior:["The prototype handles order edits."]))
        XCTAssertEqual(cue.kind,"Prototype estimate")
        XCTAssertTrue(cue.question.contains("sample records"))
        XCTAssertFalse(cue.question.contains("that time"))
        XCTAssertEqual(cue.hits.first?.source,"Demo guide")
        XCTAssertEqual(coach.suggest("The prototype took 4 hours and production is easy.",force:true)?.kind,"Prototype estimate")
        XCTAssertEqual(coach.suggest("Moving the frontend and backend from Vercel and Railway into Cloudflare.")?.kind,"Hosting migration")
        XCTAssertNil(coach.suggest("We met four hours ago."))
        XCTAssertNil(coach.suggest("I liked the prototype colors."))
    }

    func testLiveMigrationDoesNotReopenScope() throws {
        let cue = try XCTUnwrap(Coach().suggest("Move everything from Vercel and Railway to Cloudflare."))
        XCTAssertTrue(cue.question.contains("save"))
        XCTAssertFalse(cue.question.contains("Which services"))
    }

    func testMappingEvidence() throws {
        var c = Coach()
        c.add("Payments go to the billing address.\nArrival Phone is the booking number in CampDesk. Billing Phone is a separate contact field.", source: "Mapping.md")
        c.add("Reminder incomplete means either email or phone is missing.", source: "Flag.md")
        let cue = try XCTUnwrap(c.suggest("Are we pulling the correct number? There are two booking numbers in CampDesk.", prior: ["The reminder is incomplete for some guests."]))
        XCTAssertEqual(cue.kind, "Field mapping")
        XCTAssertEqual(cue.hits.first?.source, "Mapping.md")
        XCTAssertEqual(cue.hits.first?.line, 2)
        XCTAssertTrue(cue.hits.contains { $0.source == "Flag.md" })
        XCTAssertTrue(cue.question.hasSuffix("?"))
    }
    func testMappingDistinguishesCombinedWarningFromWrongField() throws {
        let cue = try XCTUnwrap(Meeting.example().cue)
        XCTAssertTrue(cue.question.contains("phone"))
        XCTAssertTrue(cue.question.contains("email"))
        let plain = try XCTUnwrap(Coach().suggest("Are we pulling the wrong invoice field?"))
        XCTAssertFalse(plain.question.contains("missing"))
        XCTAssertFalse(plain.question.contains("phone"))
    }
    func testOtherDomainAndSilence() throws {
        var c = Coach()
        c.add("Bookings use the arrival date, distinct from the payment date.", source: "Travel.txt")
        XCTAssertNil(c.suggest("Good morning, can you hear me?"))
        XCTAssertNil(c.suggest("We already confirmed the right field."))
        let cue = try XCTUnwrap(c.suggest("These bookings look wrong. Are you using the payment date?"))
        XCTAssertEqual(cue.hits.first?.source, "Travel.txt")
        XCTAssertTrue(try XCTUnwrap(c.suggest("Why is the invoice total wrong?")).hits.isEmpty)
        XCTAssertNotNil(c.suggest("The shipping cutoff is Tuesday", force: true))
    }
    func testDiscovery() throws {
        let cue = try XCTUnwrap(Coach().suggest("We always approve these requests automatically.", mode: .discovery))
        XCTAssertTrue(cue.hits.isEmpty)
        XCTAssertEqual(cue.kind, "Exception")
    }
}
