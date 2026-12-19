import XCTest
@testable import Engine
@testable import Counterexample

final class CheckTests: XCTestCase {
    @MainActor func testCheckIsSeparateAndCitesOnlyItsProject() throws {
        let desk = Desk()
        desk.holdContext = true
        desk.hear("Live meeting statement")
        desk.draft = "Unsent"
        var prior = Conversation(), other = Conversation()
        prior.project = "custom:quillbird"
        other.project = "custom:seaside"
        prior.turns = [Turn("We agreed to ship the invoice export Friday.",speaker:.others)]
        other.turns = [Turn("We agreed to ship the invoice export Sunday.",speaker:.you)]
        desk.records = [prior,other]
        let check = desk.check
        check.useModel = false
        check.analyze("Quillbird invoice export will ship Monday.",desk:desk)
        XCTAssertEqual(check.cue?.kind,"Possible change")
        XCTAssertTrue(check.cue?.hits.first?.text.contains("Friday") == true)
        XCTAssertEqual(check.cue?.hits.count,1)
        XCTAssertEqual(desk.meeting.history,["Live meeting statement"])
        XCTAssertEqual(desk.draft,"Unsent")
        XCTAssertEqual(desk.records,[prior,other])
        check.analyze("Quillbird and Seaside invoice export",desk:desk)
        XCTAssertTrue(check.cue?.hits.isEmpty == true)
        XCTAssertNil(check.scope)
        check.clear()
        XCTAssertNil(check.cue)
        XCTAssertTrue(check.text.isEmpty)
    }

    @MainActor func testSearchMaterialOnlyFollowsCurrentCheck() async {
        let desk = Desk()
        desk.projects = ["Birch","Quillbird"]
        let check = desk.check
        check.useModel = false
        check.fetch = { request in ([("Guide","Project " + request.name)],"") }
        check.analyze("Birch always approves exports",desk:desk)
        for _ in 0..<100 where check.searching { await Task.yield() }
        let initial = check.material
        XCTAssertEqual(initial.documents.first?.1,"Project Birch")
        check.analyze("Quillbird always approves exports",desk:desk)
        XCTAssertFalse(initial.valid())
        for _ in 0..<100 where check.searching { await Task.yield() }
        XCTAssertEqual(check.material.documents.map(\.1),["Project Quillbird"])
        check.preference = "-"
        check.analyze("Birch always approves exports",desk:desk)
        XCTAssertTrue(check.material.documents.isEmpty)
    }

    @MainActor func testIncomingSelectionHonorsTextOnlyWithoutInheritingAPinnedProject() {
        let desk = Desk()
        desk.projects = ["Quillbird"]
        desk.repositories = ["one/Quillbird"]
        desk.check.useModel = false
        desk.check.preference = "-"
        desk.check.fetch = { _ in ([], "") }
        desk.receive(Selection(text:"Quillbird always approves refunds.",notice:nil))
        XCTAssertNil(desk.check.scope)
        XCTAssertFalse(desk.check.searching)
        desk.check.preference = "github:one/quillbird"
        desk.receive(Selection(text:"Invoices are always late.",notice:nil))
        XCTAssertNil(desk.check.scope)
        XCTAssertEqual(desk.check.preference,"")
    }

    @MainActor func testDeploymentInvestigationUsesActualInventoryAndHonorsOptOut() async throws {
        let desk = Desk()
        let check = desk.check
        var calls = 0
        check.inventory = { discovery in
            calls += 1
            return await DeploymentInventory.read(discovery.providers,query:discovery,run:DeploymentInventoryTests.fixture)
        }
        let claim = "Morgan wants to move all frontends and backends from Vercel and Railway to Cloudflare."
        desk.receive(Selection(text:claim,notice:nil))
        XCTAssertTrue(check.searching)
        XCTAssertEqual(check.cue?.kind,"Hosting migration")
        for _ in 0..<100 where check.searching { try await Task.sleep(for:.milliseconds(10)) }
        XCTAssertEqual(check.report?.projectCount,2)
        XCTAssertTrue(check.assessment?.reason.contains("Postgres") == true)
        XCTAssertFalse(check.question.localizedCaseInsensitiveContains("loader"))
        XCTAssertTrue(check.reviewPreview.contains("birch-rest"))
        XCTAssertTrue(check.reviewPreview.contains("volume"))
        let material = check.material
        XCTAssertTrue(material.documents.contains { $0.1.contains("Postgres") })
        XCTAssertTrue(check.report?.matches.first?.detail.contains("api") == true)
        XCTAssertTrue(desk.records.isEmpty)
        desk.localRoot = FileManager.default.temporaryDirectory
        desk.chooseFolder()
        XCTAssertFalse(material.valid())
        XCTAssertTrue(check.material.documents.isEmpty)
        XCTAssertNil(check.report)
        check.preference = "-"
        desk.receive(Selection(text:claim,notice:nil))
        XCTAssertFalse(check.searching)
        XCTAssertNil(check.report)
        XCTAssertEqual(calls,1)
        check.preference = ""
        check.inventory = { discovery in
            try? await Task.sleep(for:.milliseconds(50))
            return await DeploymentInventory.read(discovery.providers,query:discovery,run:DeploymentInventoryTests.fixture)
        }
        check.analyze(claim,desk:desk)
        await Task.yield()
        check.clear()
        try await Task.sleep(for:.milliseconds(85))
        XCTAssertNil(check.report)
        XCTAssertFalse(check.searching)
    }

    @MainActor func testMigrationJudgmentDoesNotOutliveTheClaim() async {
        let desk = Desk()
        desk.models.provider = .apple
        let check = desk.check
        check.inventory = { discovery in
            await DeploymentInventory.read(discovery.providers,query:discovery,run:DeploymentInventoryTests.fixture)
        }
        check.judge = { claim,report in
            try? await Task.sleep(for:.milliseconds(60))
            return report.judged(choice:"B",quote:"",claim:claim)
        }
        check.analyze("Move everything to Cloudflare.",desk:desk)
        for _ in 0..<100 where check.searching { try? await Task.sleep(for:.milliseconds(5)) }
        XCTAssertTrue(check.thinking)
        XCTAssertTrue(check.question.contains("Railway blocked"))
        check.clear()
        try? await Task.sleep(for:.milliseconds(95))
        XCTAssertFalse(check.thinking)
        XCTAssertNil(check.assessment)
        XCTAssertTrue(check.question.isEmpty)
    }

    @MainActor func testOnDeviceMigrationJudgmentWhenRequested() async throws {
        guard ProcessInfo.processInfo.environment["CHECK_LOCAL_MODEL"] == "1", OnDevice.ready else { return }
        let desk = Desk()
        desk.models.provider = .apple
        let check = desk.check
        check.inventory = { discovery in
            await DeploymentInventory.read(discovery.providers,query:discovery,run:DeploymentInventoryTests.fixture)
        }
        for covered in [false,true] {
            let proof = " We tested with Railway blocked and verified rollback without losing writes or duplicating jobs."
            check.analyze("Move everything from Vercel and Railway to Cloudflare." + (covered ? proof : ""),desk:desk)
            for _ in 0..<240 where check.searching || check.thinking { try await Task.sleep(for:.milliseconds(50)) }
            let assessment = try XCTUnwrap(check.assessment)
            print("On-device migration",assessment.verdict,assessment.reason,assessment.question)
            XCTAssertEqual(assessment.verdict,covered ? .accept : .challenge)
            XCTAssertEqual(check.question.isEmpty,covered)
        }
    }

    @MainActor func testSignedInDeploymentClaimWhenRequested() async throws {
        guard ProcessInfo.processInfo.environment["CHECK_CONNECTIONS"] == "1" else { return }
        let desk = Desk()
        desk.repositories = ConnectedSources.catalog()
        desk.updateCatalog([])
        let check = desk.check
        check.analyze("Morgan wants to move all frontends and backends from Vercel and Railway to Cloudflare.",desk:desk)
        for _ in 0..<160 where check.searching { try await Task.sleep(for:.milliseconds(100)) }
        let report = try XCTUnwrap(check.report)
        print("Deployment claim",report.projectCount,"projects",report.matches.count,"facts",report.other.count,"other",report.notes.count,"notes")
        XCTAssertGreaterThan(report.projectCount,1)
        XCTAssertTrue(report.matches.contains { $0.source.hasPrefix("Railway") })
        XCTAssertTrue(report.matches.contains { $0.source.hasPrefix("Vercel") })
        XCTAssertTrue(check.question.contains("Cloudflare"))
    }

    @MainActor func testLateProviderAndAmbiguity() async throws {
        let desk = Desk()
        desk.projects = ["Quillbird","Seaside"]
        desk.repositories = ["one/Quillbird","one/Seaside"]
        let check = desk.check
        check.useModel = false
        var keys: [String] = []
        check.fetch = { request in
            keys.append(request.key)
            try? await Task.sleep(for:.milliseconds(70))
            return ([("Guide","The invoice export runs late.")],"")
        }
        check.analyze("Quillbird and Seaside always approve invoices.",desk:desk)
        XCTAssertFalse(check.searching)
        XCTAssertEqual(check.candidates,["github:one/quillbird","github:one/seaside"])
        check.analyze("Quillbird always approves the invoice export.",desk:desk)
        for _ in 0..<50 where keys.isEmpty { try await Task.sleep(for:.milliseconds(2)) }
        XCTAssertEqual(keys,["quillbird"])
        check.analyze("Is the mailing address field wrong?",desk:desk)
        try await Task.sleep(for:.milliseconds(120))
        XCTAssertEqual(check.cue?.kind,"Field mapping")
        XCTAssertFalse(check.searching)
        XCTAssertTrue(check.cue?.hits.isEmpty == true)
    }

    @MainActor func testAmbiguousAndArchivedProjectsNeedAnExplicitChoice() {
        let desk = Desk()
        desk.check.useModel = false
        desk.check.fetch = { _ in ([], "") }
        var prior = Conversation()
        prior.project = "github:one/quillbird"
        prior.turns = [Turn("We agreed to ship the invoice export Friday.",speaker:.others)]
        desk.records = [prior]
        desk.repositories = ["one/Quillbird","other/Quillbird"]
        desk.updateCatalog([])
        let claim = "Quillbird invoice export will ship Monday."
        desk.check.analyze(claim,desk:desk)
        XCTAssertNil(desk.check.scope)
        XCTAssertTrue(desk.check.cue?.hits.isEmpty == true)
        desk.repositories = []
        desk.updateCatalog([])
        desk.check.analyze(claim,desk:desk)
        XCTAssertNil(desk.check.scope)
        desk.check.preference = prior.project!
        desk.check.analyze(claim,desk:desk)
        XCTAssertEqual(desk.check.cue?.hits.first?.meetingID,prior.id)
        XCTAssertFalse(desk.check.searching)
    }

    @MainActor func testDisconnectCancelsPendingProjectEvidence() async throws {
        let desk = Desk()
        desk.localRoot = FileManager.default.temporaryDirectory
        desk.updateCatalog(["Quillbird"])
        desk.check.useModel = false
        desk.check.fetch = { _ in
            try? await Task.sleep(for:.milliseconds(35))
            return ([("Guide","The invoice export is private.")],"")
        }
        desk.check.analyze("Quillbird always approves the invoice export.",desk:desk)
        XCTAssertTrue(desk.check.searching)
        await Task.yield()
        XCTAssertTrue(desk.idle)
        desk.chooseFolder()
        XCTAssertTrue(desk.idle)
        XCTAssertTrue(desk.readyForDetection)
        try await Task.sleep(for:.milliseconds(70))
        XCTAssertNil(desk.check.cue)
        XCTAssertNil(desk.check.scope)
        XCTAssertFalse(desk.check.searching)
    }

    @MainActor func testFieldMappingKeepsTheSourceComparison() {
        let desk = Desk()
        desk.check.analyze("We used the wrong delivery address field.",desk:desk)
        XCTAssertTrue(desk.check.question.contains("compare the field"))
        XCTAssertFalse(desk.check.thinking)
    }

    @MainActor func testOnDeviceCheckWhenRequested() async throws {
        guard ProcessInfo.processInfo.environment["CHECK_LOCAL_MODEL"] == "1", OnDevice.ready else { return }
        let desk = Desk()
        desk.models.provider = .apple
        desk.check.analyze("Every refund is approved automatically.",desk:desk)
        for _ in 0..<240 where desk.check.thinking { try await Task.sleep(for:.milliseconds(50)) }
        print("FIXTURE Check",desk.check.assumption,desk.check.question)
        XCTAssertFalse(desk.check.thinking)
        XCTAssertTrue(desk.check.question.hasSuffix("?"))
        XCTAssertNotNil(desk.check.insight)
    }
}
