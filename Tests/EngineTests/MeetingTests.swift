import XCTest
@testable import Engine

final class MeetingTests: XCTestCase {
    func testDirectExplanationExcludesNewFacts() {
        for text in ["Why?", "Riley asked why?", "How so?", "Can you give an example?",
                     "We removed the limit and Riley asked why?", "Why for another branch?", "New topic, why?"] {
            var meeting = Meeting()
            meeting.hear("A refund can use the original card.",speaker:.others,advising:true)
            meeting.asked("That may fail if the original card has expired.")
            meeting.hear(text,speaker:.others,advising:true)
            XCTAssertEqual(meeting.directExplanation,["Why?", "Riley asked why?", "How so?", "Can you give an example?"].contains(text),text)
        }
    }

    func testShortClarificationsRetainTheDecisionAndRespectTopicBoundaries() {
        for question in ["Why?", "How so?", "Lee asked why?", "What do you mean?", "Can you explain?"] {
            var meeting = Meeting()
            let claim = "The smaller room costs less, so changing venues saves money."
            meeting.hear(claim,speaker:.others,advising:true)
            meeting.hear(question,speaker:.others,advising:true)
            XCTAssertEqual(meeting.exchange?.claim,claim)
            XCTAssertTrue(meeting.wantsExplanation)
            meeting.hear("Why is the courier late?",speaker:.typed,advising:true)
            XCTAssertNil(meeting.exchange)
            XCTAssertFalse(meeting.wantsExplanation)
            XCTAssertTrue(meeting.liveContext.isEmpty)
        }
    }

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
    func testLiveStatementsKeepWordOrderAndSpeaker() {
        for speaker in [Speaker.typed,.you,.others] {
            for text in ["Customers MANAGE bookings!", "BOOKINGS manage customers!"] {
                var m = Meeting()
                m.hear("Customers can change every booking.",speaker:.typed,advising:true)
                m.hear(text,speaker:speaker,wording:"Customers manage bookings.",advising:true)
                let said = text.hasPrefix("Customers") && speaker != .others
                XCTAssertEqual(m.exchange?.question == text,said)
            }
        }
    }

    func testLiveKeepsFirstQualificationAcrossSeveralFollowUps() throws {
        var m = Meeting()
        m.hear("The new booking screen is ready for every branch.",speaker:.typed,advising:true)
        for i in 1...5 {
            m.asked("Which branch did you verify in round \(i)?")
            m.hear("We tested branch \(i) on the demo.",speaker:.typed,advising:true)
        }
        let context = try XCTUnwrap(m.exchange).context.suffix(5).joined(separator:" ")
        XCTAssertTrue(context.contains("branch 1 on the demo"))
        XCTAssertTrue(context.contains("round 5"))
        XCTAssertTrue(context.contains("branch 5 on the demo"))
        m.dismiss()
        m.hear("Our supplier will deliver everything on time.",speaker:.typed,advising:true)
        XCTAssertNil(m.exchange)
        XCTAssertTrue(m.context.isEmpty)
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
    func testMigrationAnswerStaysOnSavings() throws {
        var m = Meeting()
        m.hear("We should move the frontend and backend from Railway and Vercel to Cloudflare.")
        m.asked(try XCTUnwrap(m.cue?.question))
        m.hear("We expect to save $400 a month on hosting.")
        let question = try XCTUnwrap(m.cue?.question)
        XCTAssertTrue(question.contains("pay for"))
        m.asked(question)
        m.hear("That includes the migration work and testing.")
        XCTAssertTrue(try XCTUnwrap(m.exchange).resolved)
        XCTAssertNil(m.cue)
        m = Meeting()
        m.hear("Move our frontend from Vercel to Cloudflare.")
        m.asked(try XCTUnwrap(m.cue?.question))
        m.hear("We expect to save a thousand dollars after all costs.")
        XCTAssertTrue(try XCTUnwrap(m.exchange).resolved)
    }

    func testPrototypeAdviceExplainsWhyTimeMightDifferInEverydayLanguage() throws {
        var m = Meeting()
        m.hear("The UI changes took four hours on our prototype so the real app should be that quick.")
        let question = try XCTUnwrap(m.cue?.question)
        XCTAssertFalse(question.contains("API"))
        m.hear(question,speaker:.you)
        m.hear("I did this on the prototype environment.")
        let follow = try XCTUnwrap(m.cue)
        let exchange = try XCTUnwrap(m.exchange)
        XCTAssertTrue(exchange.explanation.contains("time") || exchange.explanation.contains("hours"))
        XCTAssertFalse(follow.question.contains("endpoint"))
        XCTAssertTrue(follow.question.contains("customer") || follow.question.contains("real"))
        let awkward = Coach.Reply("A real API and CI could change the timing.",question:"What concrete test validates one changed field against the production save endpoint?")
        XCTAssertFalse(Coach.canUse(awkward,for:exchange))
        let vague = Coach.Reply("Only the prototype was changed.",question:"What part of the UI did you build that customers will see?")
        XCTAssertFalse(Coach.canUse(vague,for:exchange))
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
        XCTAssertTrue(follow.question.contains("real app"))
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
        XCTAssertTrue(m.cue?.question.contains("release checks") == true)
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
        XCTAssertTrue(m.exchange?.explanation.contains("testing") == true)
    }

    func testEvidenceNarrowsTheUnresolvedWork() throws {
        var m = Meeting()
        m.hear("The prototype UI took four hours so real apps should be that fast.")
        m.asked(try XCTUnwrap(m.cue?.question))
        m.hear("We tested the real API, permissions and existing records in production.")
        XCTAssertTrue(try XCTUnwrap(m.cue?.question).contains("checks before release"))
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
        XCTAssertTrue(m.exchange?.explanation.contains("what it saves") == true)
    }

    func testSameTopicAnswerKeepsTheClaim() throws {
        var m = Meeting()
        let claim = "The prototype took 4 hours so the real app should be that fast."
        m.hear(claim)
        m.hear(try XCTUnwrap(m.cue?.question),speaker:.you)
        m.hear("Those 4 hours were only for the prototype UI.")
        XCTAssertEqual(m.exchange?.claim,claim)
        XCTAssertEqual(m.cue?.kind,"Follow-up")
        m.hear("We tested the production endpoint with existing records and permissions, and CI passed.")
        XCTAssertTrue(try XCTUnwrap(m.exchange).resolved)
        XCTAssertNil(m.cue)
    }

    func testARewordedEndpointQuestionCannotDisplaceTheRemainingChecks() throws {
        var m = Meeting()
        m.hear("The prototype took 4 hours so production should be easy.")
        m.asked(try XCTUnwrap(m.cue?.question))
        m.hear("The prototype environment.")
        m.asked(try XCTUnwrap(m.cue?.question))
        m.hear("We used the existing endpoint and the real API.")
        let exchange = try XCTUnwrap(m.exchange)
        let reason = "The reply confirms the real API was used. A missing validation step could block writes, requiring backend checks or CI adjustments."
        let repeatQuestion = "Can we trace the changed field through the production save path to confirm write capability?"
        XCTAssertFalse(Coach.canUse(Coach.Reply(reason,question:repeatQuestion),for:exchange))
        XCTAssertTrue(Coach.canUse(Coach.Reply(reason,question:"Did CI cover a save with normal permissions?"),for:exchange))
    }

    func testLocalModelCanRecognizeAnEquivalentCompletedCheck() throws {
        var m = Meeting()
        m.hear("The prototype took four hours so delivery should be just as fast.")
        m.asked(try XCTUnwrap(m.cue?.question))
        m.hear("We verified the production save with an existing record, normal permissions and a green CI pipeline.")
        let verdict = Coach.Reply("The speaker reports the complete path passed.",resolved:true)
        XCTAssertTrue(Coach.canUse(verdict,for:try XCTUnwrap(m.exchange)))
    }

    func testCISuccessDoesNotProveOtherWorkWasDone() throws {
        for reply in ["CI passed but we still need to test the real API, permissions and existing records.",
                      "We skipped testing permissions and existing records on the production endpoint, but CI passed.",
                      "The real API, permissions and existing records are on the list. CI passed.",
                      "We tested the real API, permissions and existing records but CI failed."] {
            var m = Meeting()
            m.hear("The prototype took 4 hours so delivery should be quick.")
            m.asked(try XCTUnwrap(m.cue?.question))
            let start = Date()
            m.hear(reply)
            let exchange = try XCTUnwrap(m.exchange)
            let model = Coach.canUse(Coach.Reply("All checks passed.",resolved:true),for:exchange)
            print("Delivery evidence",exchange.resolved,model,-start.timeIntervalSinceNow * 1000,"ms")
            XCTAssertFalse(exchange.resolved,reply)
            XCTAssertFalse(model,reply)
        }
    }

    func testCIAndPermissionsNeedTheirOwnOutcomes() throws {
        var m = Meeting()
        m.hear("The UI in the prototype took 4 hours so production should be quick.")
        m.asked(try XCTUnwrap(m.cue?.question))
        m.hear("We tested the real API, permissions and existing records. The tests passed but CI is still running.")
        XCTAssertFalse(try XCTUnwrap(m.exchange).resolved)
        XCTAssertTrue(try XCTUnwrap(m.cue?.question).contains("checks before release"))
        XCTAssertFalse(Coach.canUse(Coach.Reply("Looks good.",resolved:true),for:try XCTUnwrap(m.exchange)))
        m.hear("Permissions failed on one account.")
        m.hear("CI passed.")
        XCTAssertFalse(try XCTUnwrap(m.exchange).resolved)
        XCTAssertTrue(try XCTUnwrap(m.cue?.question).contains("permission"))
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
