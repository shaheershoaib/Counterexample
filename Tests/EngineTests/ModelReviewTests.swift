import XCTest
@testable import Engine

final class ModelReviewTests: XCTestCase {
    func testLiveUsesOneShortDecisionAndOneDistinctFactInBothFormats() {
        let claim = "We processed every application we received, so everyone got a place."
        for structured in [false,true] {
            let first = ModelReview.preview(claim:claim,evidence:[],live:true,structured:structured)
            let next = ModelReview.examplePrompt(context:first,
                evidence:["[D1] Processing includes rejections."],structured:structured)
            for prompt in [first,next] {
                XCTAssertLessThan(prompt.count,2150)
                XCTAssertEqual(prompt.components(separatedBy:claim).count,2)
                XCTAssertEqual(prompt.components(separatedBy:"speaker's conclusion").count,2)
                XCTAssertTrue(prompt.contains("Don't claim to know what the timing excludes"))
                XCTAssertTrue(prompt.contains("Do not call records fake"))
                XCTAssertTrue(prompt.contains("one breath"))
                XCTAssertTrue(prompt.contains("28 words per line"))
                XCTAssertTrue(prompt.contains("Skip verdicts"))
                XCTAssertTrue(prompt.contains("promise beyond the evidence"))
                XCTAssertFalse(prompt.contains("PASS for routine news, weak signals"))
                XCTAssertTrue(prompt.contains("Never assume another project lacks it"))
                XCTAssertTrue(prompt.contains("Name the verified setting"))
                XCTAssertTrue(prompt.contains("without repeating the timing"))
                XCTAssertTrue(prompt.contains("test the conclusion against earlier turns"))
                XCTAssertTrue(prompt.contains("overall conclusion and why"))
                XCTAssertTrue(prompt.contains("decisive fact or action in the opening"))
                XCTAssertTrue(prompt.contains("what changes the outcome"))
                XCTAssertTrue(prompt.contains("reversing the claim"))
                XCTAssertFalse(prompt.contains("one spoken summary"))
                XCTAssertTrue(prompt.contains("what made the work smaller"))
                XCTAssertTrue(prompt.contains("Start with the concrete action or rule"))
                XCTAssertFalse(prompt.contains("Reserve the named example"))
                XCTAssertFalse(prompt.contains("acknowledge the quick part"))
            }
            XCTAssertFalse(next.contains("Use PASS when silent"))
            XCTAssertTrue(first.contains("question in the opening only"))
            XCTAssertEqual(first.contains("example, no questions"),!structured)
            XCTAssertFalse(next.contains("WHY:"))
        }
    }

    func testBothLiveOpenersRequireTheDistinctionBeforeTheProof() {
        for structured in [false,true] {
            let first = ModelReview.preview(claim:"Every venue should be quick to set up.",
                evidence:["The crew moved one table."],live:true,structured:structured)
            let next = ModelReview.examplePrompt(context:first,
                evidence:["[D1] The room was already set up."],structured:structured)
            for prompt in [first,next] {
                XCTAssertTrue(prompt.contains("speaker's conclusion"))
                XCTAssertTrue(prompt.contains("what the estimate covers"))
                XCTAssertFalse(prompt.contains("one specific task"))
                XCTAssertTrue(prompt.contains("moved one table"))
                XCTAssertTrue(prompt.contains("Only copy brackets from supplied citation labels"))
                XCTAssertTrue(prompt.contains("Action phrase verbatim in the reason"))
                XCTAssertFalse(prompt.contains("Save the supporting detail"))
            }
            XCTAssertTrue(next.contains("[D1] The room was already set up."))
            XCTAssertEqual(first.contains("WHY:"),!structured)
            XCTAssertFalse(first.contains("ASK:"),"Ask for one prefix so the provider cannot combine formats")
            XCTAssertTrue(first.contains("end with the question"))
            XCTAssertFalse(next.contains("end with the question"))
        }
    }

    func testLiveKeepsAnInferredMatchConditionalInBothReviews() {
        for onDevice in [false,true] {
            let primary = ModelReview.preview(claim:"The last exhibition took minutes to set up. Every venue should be easy.",
                evidence:["The team moved a sign in the gallery."],live:true,structured:onDevice)
            let extra = ModelReview.examplePrompt(context:primary,evidence:["[D1] The hall requires a ceiling permit."],structured:onDevice)
            for prompt in [primary,extra] {
                XCTAssertTrue(prompt.contains("possible match"))
                XCTAssertTrue(prompt.contains("conditional"))
                XCTAssertTrue(prompt.contains("moved a sign"))
                XCTAssertTrue(prompt.contains("nontechnical"))
                XCTAssertTrue(prompt.contains("screen title"))
                XCTAssertTrue(prompt.contains("colleague"))
                XCTAssertTrue(prompt.contains("in the reason"))
                XCTAssertTrue(prompt.contains("already answered"))
                XCTAssertTrue(prompt.contains("statements only"))
                XCTAssertTrue(prompt.contains("no prior knowledge"))
                XCTAssertTrue(prompt.contains("including the user"))
                XCTAssertFalse(prompt.contains("name it aloud"))
                XCTAssertFalse(prompt.contains("verbatim in the spoken line"))
                XCTAssertTrue(prompt.contains("show"))
                XCTAssertTrue(prompt.contains("who can do what"))
                XCTAssertTrue(prompt.contains("wider change"))
                XCTAssertTrue(prompt.contains("server work"))
            }
            XCTAssertTrue(primary.contains("same action and subject"))
            XCTAssertEqual(primary.contains("both mandatory lines"),!onDevice)
            XCTAssertEqual(primary.contains("REASON:"),!onDevice)
            XCTAssertFalse(primary.contains("Cite both"))
            XCTAssertFalse(extra.contains("Start with the new action"))
            XCTAssertTrue(extra.contains("No questions"))
            XCTAssertTrue(extra.contains("ceiling permit"))
            XCTAssertTrue(extra.contains("one fact only the new source supplies"))
            XCTAssertEqual(extra.contains("a label alone"),!onDevice)
            XCTAssertFalse(extra.contains("WHY:"))
        }
    }

    func testLiveAudienceAndSourceRulesAlsoApplyWithoutAttributableChanges() {
        for structured in [false,true] {
            let preview = ModelReview.preview(claim:"Their team built the entire dashboard on their own system in a day.",
                                              evidence:[],live:true,structured:structured)
            XCTAssertTrue(preview.contains("another system"))
            XCTAssertTrue(preview.contains("nontechnical"))
            XCTAssertTrue(preview.contains("conditional"))
            XCTAssertFalse(preview.contains("[R"))
            XCTAssertEqual(preview.contains("SAY:"),!structured)
            let check = ModelReview.preview(claim:"We updated a label.",evidence:[],structured:structured)
            XCTAssertFalse(check.contains("nontechnical"))
        }
    }

    func testLiveReasoningUsesSameDecisionCriteriaAcrossTopics() {
        let prompts = ["We should replace our host.", "We can ship every UI update immediately.", "Our last venue sold out, so this one will too."]
            .map { ModelReview.preview(claim:$0,evidence:[],live:true).components(separatedBy:"\nClaim\n").first }
        XCTAssertEqual(Set(prompts).count,1)
        for prompt in prompts {
            XCTAssertTrue(prompt?.contains("Grant the reported premise") == true)
            XCTAssertTrue(prompt?.contains("speaker's conclusion") == true)
            XCTAssertTrue(prompt?.contains("missing rule") == true)
            XCTAssertTrue(prompt?.contains("accepted tradeoffs") == true)
        }
    }

    func testWiderReviewKeepsTheInferenceAndSeparatesPlannedWorkFromCurrentBehavior() throws {
        let claim = "The demo took an afternoon so every change should fit that estimate."
        let source = "[R1] Seat map already reads seat records. The demo keeps reservations in memory."
        let plan = "[R2] The plan calls for a new endpoint to save reservations."
        for local in [false,true] {
            let primary = ModelReview.preview(claim:claim,evidence:[],live:true,structured:local) + "\n" + source
            let wider = ModelReview.examplePrompt(context:primary,evidence:[plan],structured:local)
            for request in [primary,wider] {
                XCTAssertTrue(request.contains("existing API"))
                XCTAssertTrue(request.contains("new endpoint"))
                XCTAssertTrue(request.contains("plan"))
                XCTAssertTrue(request.contains("simulated"))
                XCTAssertTrue(request.contains("where the records come from"))
                XCTAssertTrue(request.contains("continue the spoken reply with a specific example showing a second fact"))
                XCTAssertTrue(request.contains("No presentation instructions"))
                XCTAssertTrue(request.contains(source))
                XCTAssertEqual(request.components(separatedBy:claim).count,2)
            }
            XCTAssertEqual(wider.contains("SAY:"),!local)
            XCTAssertEqual(wider.components(separatedBy:plan).count,2)
        }
        let line = "Right, the demo was quick. The plan also calls for a new endpoint to save reservations."
        let reason = "On Seat map, reservations disappear on restart [R1]. Saving them is in the plan [R2]."
        let reply = "SAY: " + line + "\nREASON: " + reason
        let result = try ModelReview.liveAssessment(reply,citations:["[R1]"],work:["[R2]"])
        XCTAssertEqual(result.line,line)
        XCTAssertEqual(result.answer,reason)
        XCTAssertNil(result.example)
        XCTAssertThrowsError(try ModelReview.liveAssessment(reply,citations:["[R1]"],work:["[R3]"]))
    }

    func testLiveKeepsACompleteSpokenPointWhenProviderWrapsIt() throws {
        let point = "A family could make one payment for two separate memberships, so the payment count alone cannot tell us how many people should receive an invitation."
        let source = "The receipt records one transaction [R1]."
        for body in ["**SAY:** \(point)\n\n**Reason:** \(source)\n**WHY:** A second guest could lose their invitation.",
                     "SAY: \(point)\n\(source)\nWHY: A second guest could lose their invitation."] {
            let result = try ModelReview.liveAssessment(body,citations:[],work:["[R1]"])
            XCTAssertEqual(result.line,point)
            XCTAssertEqual(result.answer,source)
            XCTAssertEqual(result.example,"A second guest could lose their invitation.")
            XCTAssertThrowsError(try ModelReview.liveAssessment(body,citations:[],work:["[R2]"]))
        }
        XCTAssertThrowsError(try ModelReview.liveAssessment("SAY: \(point)\nWHY: A second guest could lose their invitation.",citations:[],work:[]))
    }

    func testLivePreparedExampleIsSeparateAndOptional() throws {
        let point = "A household can share a number."
        let base = "SAY: " + point + "\nA phone identifies a line, not necessarily a person [A]."
        let example = "If siblings register on one phone, the second registration could overwrite the first."
        for (suffix,expected) in [("",false),("\nWHY: " + example,true),("\nWHY: " + point,false),
             ("\nWHY: A decision costs 89 dollars.",false),("\nWHY: See the other record [R9].",false),
             ("\nWHY: Can you give me an example?",false),("\nWHY: " + example + "\nWHY: " + point,false)] {
            let advice = try ModelReview.liveAssessment(base + suffix,citations:["[A]"],work:[])
            XCTAssertEqual(advice.line,point)
            XCTAssertEqual(advice.example,expected ? example : nil)
            XCTAssertFalse(advice.answer.contains("WHY:"))
        }
        XCTAssertNil(try ModelReview.liveAssessment("PASS",citations:[],work:[]).example)
        XCTAssertFalse(ModelReview.preview(claim:point,evidence:[]).contains("WHY:"))
    }

    func testReportedTurnIsNeverIndependentEvidence() throws {
        let reply = "ASK: Who should get the reminder?\nThe recipient is undecided. [Latest turn]"
        let advice = try ModelReview.liveAssessment(reply,citations:[],work:[])
        XCTAssertEqual(advice.answer,"The recipient is undecided. (From this meeting)")
        XCTAssertThrowsError(try ModelReview.liveAssessment(reply,citations:[],work:["[R1]"]))
        XCTAssertThrowsError(try ModelReview.liveAssessment(reply + " [Other turn]",citations:[],work:[]))
        XCTAssertThrowsError(try ModelReview.assessment("Undecided. [Latest turn]",citations:[],work:[]))
    }

    func testLiveKeepsCorrectionsAtTheEndOfLongTurns() {
        let earlier = "The festival has paid parking. " + String(repeating:"um ",count:130) + "Correction: visitors park free."
        for structured in [true,false] {
            let prompt = ModelReview.preview(claim:"Which price goes on the sign?",evidence:[],
                conversation:[earlier],live:true,structured:structured)
            XCTAssertTrue(prompt.contains("Correction: visitors park free."))
            XCTAssertTrue(prompt.contains("festival"))
            XCTAssertFalse(prompt.contains(earlier))
        }
    }

    func testLiveFocusesOnLatestCorrection() throws {
        let start = "We could drop this package."
        let latest = "We only need to change the label."
        let text = ModelReview.preview(claim:latest,evidence:[],conversation:[start],live:true)
        XCTAssertLessThan(try XCTUnwrap(text.range(of:start)).lowerBound,try XCTUnwrap(text.range(of:latest)).lowerBound)
        let reply = ModelReview.preview(claim:start,evidence:[],conversation:["Reply: " + latest],live:true)
        XCTAssertTrue(reply.contains("Latest turn\nReply: " + latest))
        let thread = ModelReview.preview(claim:latest,evidence:[],conversation:["Room: " + start,
            "Challenge raised, not evidence. Question: Which label?", "Reply: The return address."],live:true)
        let position = try XCTUnwrap(thread.range(of:latest)).lowerBound
        XCTAssertLessThan(try XCTUnwrap(thread.range(of:start)).lowerBound,position)
        XCTAssertLessThan(position,try XCTUnwrap(thread.range(of:"Which label?")).lowerBound)
    }

    func testStructuredLiveDoesNotAskForFreeTextOrInventedSources() {
        let local = ModelReview.preview(claim:"Only one person receives the alert.",evidence:[],live:true,structured:true)
        XCTAssertFalse(local.contains("SAY:"))
        XCTAssertFalse(local.contains("ASK:"))
        XCTAssertFalse(local.contains("R citation"))
        XCTAssertTrue(local.contains("PASS"))
        XCTAssertTrue(local.contains("Only one person"))
    }

    func testExactPreviewAndProviderIsolation() async throws {
        let edited = "Evaluate what this prototype tested."
        for provider in [ModelReview.Provider.openAI,.anthropic] {
            let open = provider == .openAI
            let model = open ? "gpt-test" : "claude-test"
            let service = ModelReview { request in
                XCTAssertEqual(request.url?.absoluteString,open ? "https://api.openai.com/v1/responses" : "https://api.anthropic.com/v1/messages")
                XCTAssertEqual(request.httpMethod,"POST")
                XCTAssertEqual(request.value(forHTTPHeaderField:"Authorization"),open ? "Bearer fixture" : nil)
                XCTAssertEqual(request.value(forHTTPHeaderField:"x-api-key"),open ? nil : "fixture")
                let data = try XCTUnwrap(request.httpBody)
                XCTAssertFalse(String(decoding:data,as:UTF8.self).contains("fixture"))
                let body = try XCTUnwrap(JSONSerialization.jsonObject(with:data) as? [String:Any])
                XCTAssertEqual(body["model"] as? String,model)
                XCTAssertNil(body["tools"])
                XCTAssertNil(body["system"])
                if open {
                    XCTAssertEqual(body["input"] as? String,edited)
                    XCTAssertEqual(body["store"] as? Bool,false)
                    return (200,Data(#"{"status":"completed","output":[{"type":"message","content":[{"type":"output_text","text":"Review A"}]}]}"#.utf8))
                }
                XCTAssertEqual(body["messages"] as? [[String:String]],[["role":"user","content":edited]])
                return (200,Data(#"{"stop_reason":"end_turn","content":[{"type":"text","text":"Review B"}]}"#.utf8))
            }
            let answer = try await service.review(provider:provider,model:model,apiKey:"fixture",preview:edited)
            XCTAssertEqual(answer,open ? "Review A" : "Review B")
        }
    }

    func testRejectsInvalidParametersAndSafeFailure() async {
        let noCall = ModelReview { _ in XCTFail("Unexpected network"); throw CancellationError() }
        for (model,key) in [("gpt-test",""),("gpt test","fixture"),("gpt-test","bad\nvalue"),("gpt-fixture","fixture")] {
            do {
                _ = try await noCall.review(provider:.openAI,model:model,apiKey:key,preview:"Check this")
                XCTFail("Invalid request")
            } catch {}
        }
        for status in [200,302,401,429,503] {
            let service = ModelReview { _ in (status,Data("private content".utf8)) }
            do {
                _ = try await service.review(provider:.anthropic,model:"claude-test",apiKey:"sensitive",preview:"Check this")
                XCTFail("Invalid response")
            } catch {
                XCTAssertFalse(error.localizedDescription.contains("sensitive"))
                XCTAssertFalse(error.localizedDescription.contains("private"))
            }
        }
    }

    func testUnsupportedNumbersInAssessmentsAreRejected() async throws {
        let model = ModelReview { _ in
            (200,Data(#"{"stop_reason":"end_turn","content":[{"type":"text","text":"That requires 0.5 hours and costs $120."}]}"#.utf8))
        }
        do {
            _ = try await model.review(provider:.anthropic,model:"claude-test",apiKey:"fixture",preview:"The prototype took 4 hours.")
            XCTFail("An ungrounded estimate was shown")
        } catch ModelReview.Failure.unsupported {}
    }

    func testBothProvidersParseOnlyCompleteSearchRequests() async throws {
        for provider in [ModelReview.Provider.openAI,.anthropic] {
            for text in ["LOOKUP refunds","LOOKUP ./notes"] {
                let service = ModelReview { _ in
                    let body = provider == .openAI ?
                        #"{"status":"completed","output":[{"type":"message","content":[{"type":"output_text","text":"\#(text)"}]}]}"# :
                        #"{"stop_reason":"end_turn","content":[{"type":"text","text":"\#(text)"}]}"#
                    return (200,Data(body.utf8))
                }
                do {
                    let value = try await service.review(provider:provider,model:"test",apiKey:"fixture",preview:ReviewSearch.offer + "Check")
                    XCTAssertEqual(text,"LOOKUP refunds")
                    XCTAssertEqual(value,text)
                } catch ModelReview.Failure.lookup { XCTAssertEqual(text,"LOOKUP ./notes") }
            }
        }
    }

    func testClaudeMustFinishBeforeShowingAnAnswer() async throws {
        for stop in [nil,"pause_turn","max_tokens","refusal"] {
            let model = ModelReview { _ in
                var reply: [String:Any] = ["content":[["type":"text","text":"Partial answer"]]]
                reply["stop_reason"] = stop
                return (200,try JSONSerialization.data(withJSONObject:reply))
            }
            do {
                _ = try await model.review(provider:.anthropic,model:"claude-test",apiKey:"fixture",preview:"Check")
                XCTFail("Incomplete Claude review shown")
            } catch ModelReview.Failure.invalid {}
        }
    }

    func testInstructionsAndCitationLabelsAreNotEvidenceForCosts() async throws {
        let prompt = ModelReview.preview(claim:"A prototype took four hours.",evidence:["Mock orders"])
        for cost in [1,150] {
            let model = ModelReview { _ in
                (200,Data(#"{"stop_reason":"end_turn","content":[{"type":"text","text":"This costs $\#(cost)."}]}"#.utf8))
            }
            do {
                _ = try await model.review(provider:.anthropic,model:"claude-test",apiKey:"fixture",preview:prompt)
                XCTFail("Unsupported cost of \(cost) was shown")
            } catch ModelReview.Failure.unsupported {}
        }
    }

    func testCommitNumbersCannotJustifyAnEstimate() async throws {
        let model = ModelReview { _ in
            (200,Data(#"{"stop_reason":"end_turn","content":[{"type":"text","text":"It took 13 days [R1]."}]}"#.utf8))
        }
        let prompt = ModelReview.preview(claim:"Is it easy?",evidence:[]) + "\n[R1] Git studio @ abc13fda changed the screen."
        do {
            _ = try await model.review(provider:.anthropic,model:"test",apiKey:"fixture",preview:prompt)
            XCTFail("Used a number from a revision")
        } catch ModelReview.Failure.unsupported {}
    }

    func testSearchMetadataCannotJustifyAFigure() async throws {
        let source = String(repeating:"\n",count:149) + "Orders use a mock API."
        let prompt = try await ReviewSearch.find("orders",in:[("Guide.md",source)])
        XCTAssertTrue(prompt.contains("[Guide.md:150]"))
        for answer in ["It costs $150.","It costs $1.","[Guide.md:150] shows a mock API."] {
            let model = ModelReview { _ in
                (200,Data(#"{"stop_reason":"end_turn","content":[{"type":"text","text":"\#(answer)"}]}"#.utf8))
            }
            do {
                let result = try await model.review(provider:.anthropic,model:"test",apiKey:"fixture",preview:prompt)
                XCTAssertTrue(answer.contains("mock API"))
                XCTAssertEqual(result,answer)
            } catch ModelReview.Failure.unsupported { XCTAssertTrue(answer.contains("$")) }
        }
    }

    func testLiveRequiresTheSupportingExampleSeparately() {
        let claim = "The scheduling change was quick so all updates will be quick."
        let live = ModelReview.preview(claim:claim,evidence:["Demo runs on sample bookings"],live:true)
        XCTAssertTrue(live.contains("specific example"))
        XCTAssertTrue(live.contains("conditional"))
        XCTAssertTrue(live.contains("PASS"))
        XCTAssertFalse(ModelReview.preview(claim:claim,evidence:[]).contains("SAY:"))
    }

    func testSpeakableEvidenceComparisonFitsWithoutLosingGrounding() throws {
        let spoken = "A morning for screen updates doesn't make every update easy. The demo simulated choosing roles. The real app has to check signed-in permissions, and the plan adds a new endpoint to provide counts by team."
        let reason = "The plan names the team counts [R3]."
        func parse(_ line: String, _ detail: String) throws -> String? {
            try ModelReview.liveAssessment("SAY: \(line)\n\(detail)",citations:[],work:["[R3]"]).line
        }
        XCTAssertEqual(spoken.split(separator:" ").count,35)
        XCTAssertEqual(try parse(spoken,reason),spoken)
        XCTAssertThrowsError(try parse(spoken,"Only mentioned by a colleague [R4]."))
        let comparison = "That was quick, but we can't promise the same for every app. The prototype already showed figures by team and overall totals using a simulated team. The plan calls for the existing endpoint to return the real totals for each team."
        XCTAssertGreaterThan(comparison.split(separator:" ").count,40)
        XCTAssertEqual(try parse(comparison,reason),comparison)
        XCTAssertThrowsError(try parse(String(repeating:"example ",count:30),reason))
        XCTAssertThrowsError(try parse(spoken,reason + String(repeating:"a",count:900)))
    }

    func testLiveKeepsRepeatedVerifiedLabelsInTheReasonOnly() throws {
        let reason = "The proposed service adds a team total [R3]."
        let line = "The plan calls for the existing service to also return team totals"
        func parsed(_ suffix: String, _ proof: String) throws -> String? {
            try ModelReview.liveAssessment("SAY: \(line)\(suffix)\n\(proof)",citations:[],work:["[R2]","[R3]"]).line
        }
        XCTAssertEqual(try parsed(" [R3].",reason),line + ".")
        XCTAssertThrowsError(try parsed(" [R2].",reason))
        XCTAssertThrowsError(try parsed(" [R9].","The service provides team totals [R9]."))
        XCTAssertThrowsError(try parsed(" [R3] for each person.",reason))
    }

    func testLiveLineRequiresSafeWordingAndGroundedReason() throws {
        let reason = "The schedule uses a fake route [R2]."
        let line = "Do customers have a way to save edits?"
        let result = try ModelReview.liveAssessment("ASK: \(line)\n\(reason)",citations:[],work:["[R2]"])
        XCTAssertEqual(result.line,line)
        XCTAssertEqual(result.answer,reason)
        let combined = "That estimate covers the demo. " + line
        XCTAssertEqual(try ModelReview.liveAssessment("SAY: \(combined)\n\(reason)",citations:[],work:["[R2]"]).line,combined)
        for invalid in [
            "SAY: We have no evidence [R8].\n" + reason,
            "SAY: We only tested a demo.\nGit studio @ abc1234 shows a mock.",
            "SAY: Open https://example.com.\n" + reason,
            "ASK: " + line + "\nThe schedule uses a fake route.",
            "ASK: " + line + "\nThe schedule uses a fake route [R8].",
            "ASK: " + line + "\nSAY: We know it works.\n" + reason,
            "SAY: Are we sure? " + line + "\n" + reason,
            "SAY: Please send your password.\n" + reason,
            "PASS\n" + reason
        ] {
            XCTAssertThrowsError(try ModelReview.liveAssessment(invalid,citations:[],work:["[R2]"]),invalid)
        }
    }

    func testReviewCanAcceptThePlanWithoutAForcedQuestion() {
        let prompt = ModelReview.preview(claim:"Move everything to Cloudflare",evidence:[])
        XCTAssertTrue(prompt.contains("No material objection"))
        XCTAssertTrue(prompt.contains("scope"))
        XCTAssertFalse(prompt.contains("and one specific question or test"))
    }

    func testLocalAssessmentWhenRequested() async throws {
        guard ProcessInfo.processInfo.environment["CHECK_LOCAL_MODEL"] == "1", OnDevice.ready else { return }
        let local = ModelReview { _ in XCTFail("Local review used network"); throw CancellationError() }
        let prompt = ModelReview.preview(claim:"A prototype took four hours. The live change should take that long too.",
                                         evidence:["Prototype guide: The demo uses mock orders."])
        let result = try await local.review(preview:prompt)
        XCTAssertFalse(result.isEmpty)
        print("Local synthetic review",result.prefix(520))
    }
}
