import XCTest
@testable import Counterexample
@testable import Engine

@MainActor
final class LiveConsistencyTests: XCTestCase {
    private func settle(_ run: ReviewRun) async throws {
        for _ in 0..<200 where run.busy { try await Task.sleep(for:.milliseconds(10)) }
        XCTAssertFalse(run.busy)
    }

    func testRankedAndDelayedPolicyGiveTheSameExampleAndImmediateExplanation() async throws {
        let point = "Some online bookings still need approval before anyone can come in."
        let fact = "School groups need approval before they can visit."
        let policy = "Museum bookings for school groups need approval before they can visit."
        for delayed in [false,true] {
            for speaker in [Speaker.typed,.others,.you] {
                let desk = Desk(), run = desk.models.live
                desk.retaining = false
                desk.manual = speaker == .typed
                desk.models.liveEnabled = true
                if delayed {
                    desk.meeting.coach.add("Museum bookings are available online.",source:"FAQ")
                    desk.manualSources = [("Visitor policy",policy)]
                    run.searchDocuments = { query,documents,subject in
                        try await Task.sleep(for:.milliseconds(120))
                        return try await ReviewSearch.find(query,in:documents,subject:subject)
                    }
                } else {
                    desk.meeting.coach.add(policy,source:"Visitor policy")
                }
                let citation = delayed ? "[D1]" : "[A]"
                var calls = 0
                run.perform = { _,_,_,prompt in
                    calls += 1
                    if delayed && calls == 1 { return "SAY: \(point)\nOnline booking only covers the reservation." }
                    XCTAssertTrue(prompt.contains(citation + " Visitor policy"))
                    XCTAssertTrue(prompt.contains("what changes the outcome"))
                    XCTAssertFalse(prompt.contains("Save names and details"))
                    return "SAY: \(point)\n\(fact) \(citation)"
                }
                desk.hear("All museum bookings mean you can visit immediately.",speaker:speaker)
                try await settle(run)
                let id = try XCTUnwrap(run.turnID)
                let original = try XCTUnwrap(run.advice(for:id))
                XCTAssertEqual(original.line,point)
                XCTAssertNil(original.investigation)
                XCTAssertEqual(original.spokenExample,fact)
                XCTAssertTrue(original.reason.contains(citation))
                XCTAssertTrue(original.evidence.contains { $0.hasPrefix(citation + " Visitor policy") && $0.contains(policy) })
                XCTAssertEqual(calls,delayed ? 2 : 1)
                if speaker == .typed { desk.asked() }
                desk.hear("Why?",speaker:speaker)
                XCTAssertFalse(run.busy)
                XCTAssertEqual(run.spokenLine,fact)
                XCTAssertEqual(calls,delayed ? 2 : 1)
                XCTAssertTrue(run.requests.isEmpty)
                XCTAssertEqual(run.evidence,original.evidence)
                XCTAssertEqual(run.advice(for:id)?.line,point)
                desk.models.endMeeting()
            }
        }
    }

    func testRankedFactCannotOutliveItsContextOrOverridePass() async throws {
        for event in ["correction","topic","withdrawal","disabled","pass","invented"] {
            let desk = Desk(), run = desk.models.live
            desk.retaining = false
            desk.manual = true
            desk.models.liveEnabled = true
            desk.meeting.coach.add("Library returns incur a fee for damaged books.",source:"Library fees")
            var calls = 0
            run.perform = { _,_,_,prompt in
                calls += 1
                guard calls == 1, event != "pass" else { return "PASS" }
                XCTAssertTrue(prompt.contains("[A] Library fees"))
                let label = event == "invented" ? "[B]" : "[A]"
                return "SAY: Some returns still cost money.\nThe library charges for damaged books \(label)."
            }
            desk.hear("Library returns are always free for all books.")
            try await settle(run)
            if event == "pass" || event == "invented" {
                XCTAssertNil(run.spokenLine,event)
                XCTAssertEqual(run.quiet,event == "pass")
            } else {
                let id = try XCTUnwrap(run.turnID)
                XCTAssertEqual(run.advice(for:id)?.spokenExample,"The library charges for damaged books.")
                var next = "Why?"
                switch event {
                case "correction": next = "Actually we already charge for damaged books. Someone asked why?"
                case "topic": next = "New topic, why?"
                case "withdrawal": desk.clearSources()
                case "disabled": desk.models.liveEnabled = false; desk.models.liveEnabled = true
                default: break
                }
                desk.hear(next)
                try await settle(run)
                XCTAssertEqual(calls,2,event)
                XCTAssertNil(run.spokenLine,event)
            }
            desk.models.endMeeting()
        }
    }

    func testOnlyDistinctFactsWithTheirOwnSourceCanBeSpoken() {
        let line = "We can't promise every guest a room."
        let fact = "The hotel only reserves ten rooms."
        let proof = ["[A] Hotel terms · \(fact) See [B] and [D1]."]
        func advice(_ reason: String) -> TurnAdvice {
            TurnAdvice(line:line,reason:reason,evidence:proof,limitation:nil,status:"")
        }
        for detail in [line + " [A]",fact,fact + " [A] [B]",fact + " [D1]",fact + " [A] [R2]"] {
            XCTAssertNil(advice(detail).spokenExample,detail)
        }
        var linked = advice(fact + " [R2]")
        XCTAssertNil(linked.spokenExample)
        linked.change = WorkEvidence.ScreenChange(screen:"Group bookings",trail:["Bookings"],observed:fact,
            context:"Rooms held for the group.",reference:"booking @ abcdef12 · group.tsx · line 42")
        XCTAssertEqual(linked.spokenExample,fact)
    }
}
