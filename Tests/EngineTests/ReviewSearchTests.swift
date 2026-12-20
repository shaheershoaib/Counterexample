import XCTest
@testable import Engine
@testable import Counterexample

final class ReviewSearchTests: XCTestCase {
    @MainActor func testLiveLookupCannotReviveAnIncidentalMatch() async throws {
        let desk = Desk(), run = desk.models.live
        desk.retaining = false
        desk.holdContext = true
        desk.manual = true
        desk.models.liveEnabled = true
        desk.manualSources = [("Notes","Sam made edits to the tour.\nSam sent the PDF.\nSam edited the UI for refunds.")]
        var requests = [String]()
        run.perform = { _,_,_,prompt in
            requests.append(prompt)
            return requests.count == 1 ? "LOOKUP Sam" : "PASS"
        }
        desk.hear("Did Sam make UI edits?")
        for _ in 0..<200 where run.busy { try await Task.sleep(for:.milliseconds(10)) }
        XCTAssertEqual(requests.count,2)
        let last = try XCTUnwrap(requests.last)
        XCTAssertFalse(last.contains("PDF") || last.contains("the tour"))
        XCTAssertTrue(last.contains("[Notes:3]"))
        XCTAssertEqual(run.evidence.count,1)
    }

    @MainActor func testAdvisorStartsOnlyWithConsentAndStaysScoped() async throws {
        let desk = Desk()
        desk.retaining = false
        desk.manual = true
        desk.holdContext = true
        let settings = desk.models
        settings.search = .automatic
        settings.provider = .anthropic
        settings.key = "fixture-key"
        var sent: [String] = []
        settings.live.perform = { provider,_,_,prompt in
            XCTAssertEqual(provider,.anthropic)
            sent.append(prompt)
            if sent.count == 1 { return "LOOKUP order edits" }
            return "The order screen uses sample records.\nCan customers save those edits?"
        }
        desk.manualSources = [("Guide","Order edits use sample records.")]
        desk.hear("The order prototype took four hours so the app should be quick.")
        XCTAssertTrue(sent.isEmpty)
        settings.liveEnabled = true
        desk.refresh()
        XCTAssertFalse(settings.live.busy)
        desk.hear("I did this on the prototype environment.")
        for _ in 0..<100 where settings.live.busy { try await Task.sleep(for:.milliseconds(10)) }
        XCTAssertEqual(sent.count,2)
        XCTAssertTrue(sent.last?.contains("Order edits use sample records.") == true)
        XCTAssertTrue(sent.first?.contains("four hours") == true)
        XCTAssertEqual(desk.wording,"Can customers save those edits?")
        XCTAssertTrue(desk.records.isEmpty)
        desk.reset()
        XCTAssertFalse(settings.liveEnabled)
        XCTAssertTrue(settings.live.answer.isEmpty)
        XCTAssertTrue(settings.live.requests.isEmpty)
    }

    @MainActor func testCheckCloudRequiresAnExplicitInvestigationAndCanBeRevoked() async throws {
        let desk = Desk(), settings = desk.models
        desk.check.useModel = false
        settings.provider = .openAI
        settings.key = "key-test"
        settings.search = .automatic
        var sent: [String] = []
        settings.checkRun.perform = { _,_,_,prompt in sent.append(prompt); return "No material objection." }
        desk.receive(Selection(text:"This applies to all orders.",notice:nil))
        XCTAssertFalse(settings.checkRun.busy)
        try await Task.sleep(for:.milliseconds(300))
        XCTAssertTrue(sent.isEmpty)
        desk.check.preference = "-"
        desk.check.analyze("All orders are ready.",desk:desk,explicit:true)
        for _ in 0..<100 where settings.checkRun.busy { try await Task.sleep(for:.milliseconds(10)) }
        XCTAssertEqual(sent.count,1)
        XCTAssertFalse(sent.first?.contains("LOOKUP") == true)
        XCTAssertEqual(settings.checkRun.answer,"No material objection.")
        settings.key = ""
        XCTAssertTrue(settings.checkRun.answer.isEmpty)
        XCTAssertFalse(settings.ready)
        XCTAssertFalse(settings.liveEnabled)
    }

    func testProviderKeywordFormattingWithinTheExistingSearchBoundary() throws {
        for input in ["LOOKUP:  booking   prototype", "LOOKUP booking, prototype", "LOOKUP booking prototype 4"] {
            XCTAssertEqual(try ReviewSearch.query(input),"booking prototype")
        }
        for input in ["LOOKUP: file://private","LOOKUP: orders\nbilling","LOOKUP ../checkout","LOOKUP 1234","LOOKUP booking;run"] {
            XCTAssertThrowsError(try ReviewSearch.query(input))
        }
    }

    func testStrictQueryAndSourceFiltering() async throws {
        for malformed in ["LOOKUP ../../keys","LOOKUP orders;curl", "LOOKUP", "LOOKUP same\nmore", "LOOKUP a b c d e f"] {
            XCTAssertThrowsError(try ReviewSearch.query(malformed))
        }
        XCTAssertNil(try ReviewSearch.query("Check the mock API."))
        let request = try XCTUnwrap(ReviewSearch.query("LOOKUP orders save"))
        let result = try await ReviewSearch.find(request,in:[
            ("Guide.md","Orders password hidden\nOrders save through the billing API.\nOrders https://example.org"),
            ("credentials","Orders bad"),
            ("More","Orders API\nOrders test\nOrders shipping\nOrders last")
        ])
        XCTAssertTrue(result.contains("Guide.md:2"))
        XCTAssertTrue(result.contains("billing API"))
        for secret in ["password","hidden","https://","credentials","bad","Orders last"] {
            XCTAssertFalse(result.contains(secret))
        }
        let empty = try await ReviewSearch.find(request,in:[("Doc","Receipt date")])
        XCTAssertTrue(empty.contains("No matching"))
    }

    @MainActor func testSearchSettingPersistsWithoutSavingCredentials() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName:suite))
        defer { defaults.removePersistentDomain(forName:suite) }
        let settings = ReviewSettings(defaults:defaults)
        settings.search = .off
        settings.provider = .anthropic
        settings.key = "fictional"
        let reopened = ReviewSettings(defaults:defaults)
        XCTAssertEqual(reopened.search,.off)
        XCTAssertEqual(reopened.provider,.anthropic)
        XCTAssertFalse(reopened.ready)
        reopened.provider = .anthropic
        XCTAssertEqual(reopened.key,"")
    }

    @MainActor func testAutomaticAndPreviewModes() async throws {
        for provider in [ModelReview.Provider.anthropic,.openAI] {
            for mode in [ReviewSearch.Mode.automatic,.preview,.off] {
                let settings = ReviewSettings()
                XCTAssertEqual(settings.search,.automatic)
                settings.provider = provider
                settings.key = "fake-key"
                settings.search = mode
                var sent: [String] = []
                let run = ReviewRun()
                run.perform = { p,_,_,text in
                    XCTAssertEqual(p,provider)
                    sent.append(text)
                    return sent.count == 1 && mode != .off ? "LOOKUP invoice" : "Confirm billing."
                }
                let source = ReviewMaterial(documents:[("Notes.md","Invoice edits require approval.")])
                let first = mode == .off ? "Review" : ReviewSearch.offer + "Review"
                XCTAssertTrue(sent.isEmpty)
                run.start(settings,preview:first,material:source)
                await finish(run)
                XCTAssertEqual(sent.first,first)
                if mode == .preview {
                    XCTAssertEqual(sent.count,1)
                    XCTAssertTrue(run.draft?.contains("Notes.md:1") == true)
                    run.draft = "Redacted"
                    run.approve(settings,material:source)
                    await finish(run)
                    XCTAssertEqual(sent.last,"Redacted")
                } else if mode == .automatic {
                    XCTAssertTrue(sent.last?.contains("Notes.md:1") == true)
                    XCTAssertTrue(sent.last?.contains("require approval") == true)
                }
                XCTAssertEqual(sent.count,mode == .off ? 1 : 2)
                XCTAssertEqual(run.requests,sent)
                XCTAssertEqual(run.answer,"Confirm billing.")
            }
        }
    }

    @MainActor func testDraftCannotMoveToAnotherProvider() async {
        let settings = ReviewSettings()
        settings.provider = .openAI
        settings.search = .preview
        let run = ReviewRun()
        var calls = 0
        run.perform = { _,_,_,_ in calls += 1; return "LOOKUP invoice" }
        let scope = ReviewMaterial(documents:[("Demo","Invoice edit")])
        run.start(settings,preview:ReviewSearch.offer + "Check",material:scope)
        await finish(run)
        XCTAssertNotNil(run.draft)
        settings.provider = .anthropic
        run.approve(settings,material:scope)
        await finish(run)
        XCTAssertEqual(calls,1)
        XCTAssertNil(run.draft)
    }

    @MainActor func testStaleScopeCancellationSecretsAndSecondSearch() async {
        for scenario in ["clear","cancel","key","repeat","edited","provider"] {
            let settings = ReviewSettings()
            settings.provider = .openAI
            settings.key = "test-only-key"
            let run = ReviewRun()
            var sent = 0
            var valid = true
            run.perform = { _,_,_,_ in
                sent += 1
                if scenario == "clear" { valid = false }
                if scenario == "cancel" { run.cancel() }
                if scenario == "provider" { settings.provider = .anthropic }
                return "LOOKUP invoice"
            }
            let line = scenario == "key" ? "Invoice test-only-key" : "Invoice needs approval"
            let material = ReviewMaterial(documents:[("Demo",line)],valid:{ valid })
            run.start(settings,preview:ReviewSearch.offer + "Question",material:material,edited:scenario == "edited")
            await finish(run)
            XCTAssertEqual(sent,scenario == "repeat" ? 2 : 1,scenario)
            XCTAssertTrue(run.answer.isEmpty)
            XCTAssertEqual(run.draft != nil,scenario == "edited")
            run.cancel()
            XCTAssertTrue(run.requests.isEmpty)
        }
    }

    @MainActor private func finish(_ run: ReviewRun) async {
        for _ in 0..<200 where run.busy { try? await Task.sleep(for:.milliseconds(5)) }
        XCTAssertFalse(run.busy)
    }
}
