import XCTest
@testable import Engine
@testable import Counterexample

final class ReviewSearchTests: XCTestCase {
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
        XCTAssertEqual(reopened.provider,.apple)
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
