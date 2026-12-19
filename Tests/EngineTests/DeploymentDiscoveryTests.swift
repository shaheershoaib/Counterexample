import XCTest
@testable import Engine

final class DeploymentDiscoveryTests: XCTestCase {
    let input = "Morgan wants to move all frontends and backends from Vercel and Railway to Cloudflare."
    let inventory = DeploymentInventory(rows:[
        .init(provider:.railway,name:"birch-rest",team:"Lab",environment:"production",
              services:[.init(name:"pg-loader",status:"SUCCESS"),.init(name:"Postgres",status:"SUCCESS",volume:true)]),
        .init(provider:.railway,name:"birch-rest",team:"Lab",environment:"sandbox",services:[.init(name:"api",status:"SUCCESS")]),
        .init(provider:.vercel,name:"birch-spa",team:"studio",hasDeployment:true),
        .init(provider:.vercel,name:"side-site",team:"personal",hasDeployment:true)
    ],coverage:["Railway · 1 project","Vercel · 2 projects"])

    func testUnnamedMoveFindsRealDependenciesAndSeparatesOtherSites() throws {
        let query = try XCTUnwrap(DeploymentDiscovery(input,projects:[]))
        XCTAssertEqual(query.providers,[.railway,.vercel])
        let report = query.report(inventory)
        XCTAssertEqual(report.matches.map(\.name),["birch-rest","birch-rest","birch-spa"])
        XCTAssertEqual(report.other.map(\.name),["side-site"])
        XCTAssertTrue(report.question.contains("Postgres"))
        XCTAssertTrue(report.question.contains("pg-loader"))
        XCTAssertTrue(report.question.contains("Cloudflare"))
        XCTAssertTrue(report.notes.joined().contains("sandbox"))
        XCTAssertTrue(report.notes.joined().contains("volume"))
        XCTAssertEqual(report.matches[0].link,nil)
    }

    func testAFullMoveGetsOneFalsifiableObjectionInsteadOfReopeningScope() throws {
        for claim in [input,"Move everything from Vercel and Railway to Cloudflare."] {
            let report = try XCTUnwrap(DeploymentDiscovery(claim,projects:[])).report(inventory)
            print("Migration intervention",report.question)
            XCTAssertFalse(report.question.contains("stay on Railway"))
            XCTAssertFalse(report.question.hasPrefix("Should "))
            XCTAssertTrue(report.question.contains("Railway blocked"))
            XCTAssertTrue(report.question.contains("Postgres"))
            XCTAssertTrue(report.question.contains("pg-loader"))
            XCTAssertTrue(report.question.contains("Cloudflare"))
            XCTAssertEqual(report.question.filter { $0 == "?" }.count,1)
        }
    }

    func testNoEvidenceAndNoMaterialObjectionDoNotForceAQuestion() throws {
        let query = try XCTUnwrap(DeploymentDiscovery("Move Birch from Vercel to Cloudflare",projects:[]))
        let verified = DeploymentInventory(rows:[.init(provider:.vercel,name:"birch",team:"Studio",hasDeployment:true)],coverage:["Vercel · 1 project"])
        XCTAssertEqual(query.report(verified).assessment.verdict,.accept)
        XCTAssertEqual(query.report(verified).question,"")
        XCTAssertEqual(query.report(DeploymentInventory(coverage:["Vercel unavailable"])).assessment.verdict,.unknown)
        var limited = verified
        limited.coverage = ["Vercel · 1 project (partial)"]
        XCTAssertEqual(query.report(limited).assessment.verdict,.unknown)
        XCTAssertEqual(query.report(DeploymentInventory(coverage:["Vercel unavailable"])).question,"")
    }

    func testTheAssessmentUsesOnlyTheSameEnvironmentAndRejectsFalseClearance() throws {
        let report = try XCTUnwrap(DeploymentDiscovery(input,projects:[])).report(inventory)
        XCTAssertEqual(report.assessment.verdict,.challenge)
        XCTAssertTrue(report.assessment.reason.contains("birch-rest / production"))
        XCTAssertTrue(report.assessment.reason.contains("volume"))
        let ignored = report.judged(choice:"PASS",quote:"We tested everything with Railway blocked.",claim:input)
        XCTAssertEqual(ignored.verdict,.challenge)
        XCTAssertEqual(report.judged(choice:"PASS",quote:input,claim:input).verdict,.challenge)
        let proof = "We tested with Railway blocked and verified rollback without losing writes or duplicating jobs."
        XCTAssertEqual(report.judged(choice:"PASS",quote:proof,claim:input + " " + proof).verdict,.accept)
        XCTAssertEqual(report.judged(choice:"PASS",quote:proof,claim:input + " " + proof).question,"")
        let failure = "We tested with Railway blocked and verified rollback lost writes and duplicated jobs."
        XCTAssertEqual(report.judged(choice:"PASS",quote:failure,claim:input + " " + failure).verdict,.challenge)
        XCTAssertEqual(report.judged(choice:"PASS",quote:proof,claim:input + " " + proof + " But retries failed.").verdict,.challenge)
        var unrelated = inventory
        unrelated.rows[0].services.removeFirst()
        unrelated.rows[1].services = [.init(name:"pg-loader",status:"SUCCESS")]
        XCTAssertFalse(try XCTUnwrap(DeploymentDiscovery(input,projects:[])).report(unrelated).question.contains("pg-loader"))
    }

    func testUncoveredOrContradictoryRehearsalsStillRequireAChallenge() throws {
        let report = try XCTUnwrap(DeploymentDiscovery(input,projects:[])).report(inventory)
        let proof = "We tested with Railway blocked, rollback preserved writes"
        let losses = ["4 writes","1 write","four writes","4 new writes","the latest updates"]
        let failures = losses.map { proof + " with no duplicates. But we lost " + $0 + "." }
        for line in [proof,proof + " but workers are non-idempotent."] + failures {
            let result = report.judged(choice:"PASS",quote:line,claim:input + " " + line)
            XCTAssertEqual(result.verdict,.challenge,line)
        }
        XCTAssertEqual(report.judged(choice:"PASS",quote:proof,claim:input + " " + proof).risk,.retry)
    }

    func testRetainedBackendIsNotPartOfTheMove() throws {
        for proposal in ["Move Birch frontend from Vercel to Cloudflare. Backend and Postgres stay on Railway.",
                         "Move Birch frontend from Vercel to Cloudflare. Leave the backend on Railway.",
                         "Move Birch frontend to Cloudflare but keep the backend on Railway."] {
            let report = try XCTUnwrap(DeploymentDiscovery(proposal,projects:[])).report(inventory)
            XCTAssertFalse(report.question.contains("Railway blocked"))
            XCTAssertFalse(report.question.contains("pg-loader"))
            // With only Railway named, its retained services give us no frontend evidence.
            XCTAssertEqual(report.assessment.verdict,proposal.contains("Vercel") ? .accept : .unknown)
            XCTAssertFalse(report.matches.contains { $0.source.hasPrefix("Railway") })
        }
    }

    func testNamedFamiliesServicesAndManualFilters() throws {
        for prefix in ["Birch","pg-loader"] {
            let query = try XCTUnwrap(DeploymentDiscovery(prefix + " " + input,projects:[]))
            let report = query.report(inventory)
            XCTAssertEqual(Set(report.matches.map(\.name)),["birch-rest","birch-spa"])
            XCTAssertTrue(report.other.isEmpty)
        }
        let narrow = try XCTUnwrap(DeploymentDiscovery(input,projects:[],manual:"side-site"))
        XCTAssertEqual(narrow.report(inventory).matches.map(\.name),["side-site"])
        let two = try XCTUnwrap(DeploymentDiscovery("Move Birch and Side Site from Vercel and Railway",projects:[]))
        XCTAssertEqual(Set(two.report(inventory).matches.map(\.name)),["birch-rest","birch-spa","side-site"])
        XCTAssertTrue(try XCTUnwrap(DeploymentDiscovery("Move Jasper from Railway",projects:["jasper"])).report(inventory).matches.isEmpty)
        XCTAssertNil(DeploymentDiscovery("We always allow refunds.",projects:[]))
        XCTAssertNil(DeploymentDiscovery("Is the frontend using the wrong field?",projects:[]))
    }

    func testManualNameWithTwoHostingTeamsDoesNotChooseEither() throws {
        var duplicated = inventory
        duplicated.rows.append(.init(provider:.vercel,name:"side-site",team:"another"))
        let narrow = try XCTUnwrap(DeploymentDiscovery(input,projects:[],manual:"side-site"))
        XCTAssertTrue(narrow.report(duplicated).matches.isEmpty)
    }

    func testVagueWordsNeverSelectUnrelatedProjectsOrReverseDestination() throws {
        var examples = inventory
        examples.rows.append(.init(provider:.railway,name:"other",team:"Lab",services:[.init(name:"web",status:"SUCCESS")]))
        let named = try XCTUnwrap(DeploymentDiscovery("Move Birch web app from Vercel and Railway",projects:[]))
        XCTAssertFalse(named.report(examples).matches.contains { $0.name == "other" })
        for claim in ["Move project Jasper from Railway","Move Jasper from Railway","Move project Jasper-API from Railway","Move Jasper app from Railway"] {
            XCTAssertTrue(try XCTUnwrap(DeploymentDiscovery(claim,projects:[])).report(examples).matches.isEmpty)
        }
        XCTAssertNil(DeploymentDiscovery("We are hosting a birthday party.",projects:[]))
        XCTAssertNil(DeploymentDiscovery("The railway station opens at six.",projects:[]))
        XCTAssertNil(DeploymentDiscovery("The railway workers are on strike.",projects:[]))
        for claim in ["Move the websites to Cloudflare from Vercel","Move our web apps from Vercel","Move frontends and backends from Vercel and Railway to Cloudflare"] {
            XCTAssertFalse(try XCTUnwrap(DeploymentDiscovery(claim,projects:[])).report(examples).matches.isEmpty)
        }
        for claim in ["The app is on Cloudflare and should move to Vercel","Is Birch on Cloudflare or Vercel?"] {
            let report = try XCTUnwrap(DeploymentDiscovery(claim,projects:[])).report(examples)
            XCTAssertFalse(report.notes.joined().contains("Cloudflare is the requested destination"))
            XCTAssertFalse(report.question.contains("to Cloudflare"))
        }
    }

    func testDifferentProviderNameKeepsExactRepositoryService() throws {
        let query = try XCTUnwrap(DeploymentDiscovery("Move birch-rest from Railway",projects:["birch-rest","birch-spa"]))
        let data = DeploymentInventory(rows:[.init(provider:.railway,name:"eager-tulip",team:"Lab",
            services:[.init(name:"birch-rest",status:"SUCCESS"),.init(name:"Redis",status:"SUCCESS")])])
        XCTAssertEqual(query.report(data).matches.first?.name,"eager-tulip")
        XCTAssertTrue(query.report(data).question.contains("Redis"))
    }

    func testNoInventedDeploymentOrDestination() throws {
        let query = try XCTUnwrap(DeploymentDiscovery("Which workloads run on Railway?",projects:[]))
        XCTAssertEqual(query.providers,[.railway])
        let report = query.report(DeploymentInventory(coverage:["Railway unavailable"]))
        XCTAssertTrue(report.matches.isEmpty)
        XCTAssertFalse(report.question.contains("Cloudflare"))
        XCTAssertEqual(report.coverage,["Railway unavailable"])
    }
}
