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
