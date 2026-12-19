import XCTest
@testable import Engine

final class DeploymentInventoryTests: XCTestCase {
    static let project = "10000000-0000-4000-8000-000000000001"
    static let environment = "20000000-0000-4000-8000-000000000002"

    static func fixture(_ provider: HostPlatform, _ args: [String]) throws -> Data {
        switch args.first {
        case "list":
            return Data(#"[{"id":"\#(project)","name":"birch-rest","workspace":{"name":"Lab"},"environments":{"edges":[{"node":{"name":"sandbox","canAccess":true,"id":"\#(environment)"}}]},"services":{"edges":[{"node":{"name":"api"}}]}}]"#.utf8)
        case "service":
            XCTAssertEqual(args,["service","list","--project",project,"--environment",environment,"--json"])
            return Data(#"[{"name":"api","status":"SUCCESS","url":"private","deploymentStopped":false},{"name":"Postgres","status":"SUCCESS","volumes":[{"mountPath":"private"}]}]"#.utf8)
        case "teams":
            return Data(#"{"teams":[{"slug":"studio"},{"slug":"--bad"}]}"#.utf8)
        case "project":
            XCTAssertTrue(args.contains("studio"))
            XCTAssertFalse(args.contains("--bad"))
            return Data(#"{"projects":[{"name":"birch-spa","latestProductionUrl":"private","nodeVersion":"22.x"}],"pagination":{"next":null}}"#.utf8)
        default: throw CancellationError()
        }
    }

    func testInventoryUsesTypedFieldsAndReportsSkippedScopes() async throws {
        let result = await DeploymentInventory.read([.railway,.vercel],run:Self.fixture)
        let api = try XCTUnwrap(result.rows.first { $0.name == "birch-rest" })
        XCTAssertEqual(api.environment,"sandbox")
        XCTAssertEqual(api.services.map(\.status),["SUCCESS","SUCCESS"])
        XCTAssertTrue(api.services[1].volume)
        XCTAssertEqual(result.rows.first(where:{ $0.provider == .vercel })?.hasDeployment,true)
        XCTAssertFalse(String(describing:result).contains("private"))
        XCTAssertTrue(result.coverage.contains { $0.contains("Vercel") && $0.contains("partial") })
    }

    func testVercelReadsTheNextPageForTheSameTeam() async {
        let result = await DeploymentInventory.read([.vercel]) { provider,args in
            if args.first == "project" && !args.contains("--next") {
                return Data(#"{"projects":[{"name":"sample"}],"pagination":{"next":5328}}"#.utf8)
            }
            if args.first == "project" { XCTAssertTrue(args.contains("5328")) }
            return try Self.fixture(provider,args)
        }
        XCTAssertEqual(result.rows.map(\.name),["birch-spa","sample"])
    }

    func testIndependentFailureAndExplicitEmpty() async {
        let result = await DeploymentInventory.read([.railway,.vercel]) { provider,args in
            if provider == .vercel { throw URLError(.timedOut) }
            return Data("[]".utf8)
        }
        XCTAssertTrue(result.coverage.contains("Vercel unavailable"))
        XCTAssertTrue(result.coverage.contains("Railway · 0 projects"))
    }

    func testNamedProjectBeyondEnvironmentBudgetGetsCheckedFirst() async throws {
        let discovery = try XCTUnwrap(DeploymentDiscovery("Move Birch from Railway",projects:[]))
        let result = await DeploymentInventory.read([.railway],query:discovery) { provider,args in
            if args.first != "list" { return try Self.fixture(provider,args) }
            let data = try Self.fixture(provider,args)
            let row = try XCTUnwrap((JSONSerialization.jsonObject(with:data) as? [[String:Any]])?.first)
            var other = row
            other["name"] = "another"
            return try JSONSerialization.data(withJSONObject:Array(repeating:other,count:6) + [row])
        }
        let report = discovery.report(result)
        XCTAssertTrue(report.matches.first?.detail.contains("Postgres") == true)
        XCTAssertTrue(report.coverage.first?.contains("partial") == true)
    }

    func testSignedInInventoryWhenRequested() async {
        guard ProcessInfo.processInfo.environment["CHECK_CONNECTIONS"] == "1" else { return }
        let start = Date()
        let inventory = await DeploymentInventory.read([.railway,.vercel])
        print("Inventory coverage",inventory.coverage,"services",inventory.rows.flatMap(\.services).count)
        XCTAssertTrue(inventory.rows.contains { $0.provider == .railway && !$0.services.isEmpty })
        XCTAssertTrue(inventory.rows.contains { $0.provider == .vercel && $0.hasDeployment })
        XCTAssertLessThan(-start.timeIntervalSinceNow,15.5)
    }
}
