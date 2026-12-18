import XCTest
@testable import Engine

final class ConnectionTests: XCTestCase {
    func testCalendarFiltersAndConflicts() throws {
        let start = "2026-12-10T18:00:00Z", end = "2026-12-10T19:00:00Z"
        let base = ["summary":"Northstar review","start":start,"end":end]
        let events = [base,base,base.merging(["status":"cancelled"]){$1},
                      base.merging(["my_response_status":"declined"]){$1},
                      base.merging(["transparency":"transparent"]){$1}]
        let result = ConnectedSources.events(events)
        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(Appointment.current(result, at: try XCTUnwrap(ISO8601DateFormatter().date(from:start))).count,1)
    }

    func testScopedSlackAndGitHub() {
        let raw = """
        ### First result
        Channel: #northstar-team (ID: 1)
        From: A speaker
        Text:
        > Delivery requires approval.
        > password: hidden
        ### Second result
        Channel: #elsewhere (ID: 2)
        Text:
        > Unrelated
        """
        let slack = ConnectedSources.slack(raw, key:"northstar")
        XCTAssertEqual(slack.count,1)
        XCTAssertEqual(slack.first?.1.trimmingCharacters(in:.whitespacesAndNewlines),"Delivery requires approval.")
        let issues = [["url":"https://github.com/org/northstar-app/pull/123","title":"Trace the order"],
                      ["url":"https://github.com/org/other/pull/42","title":"Northstar unrelated"]]
        let prs = ConnectedSources.pullRequests(issues,key:"northstar")
        XCTAssertEqual(prs.count,1)
        XCTAssertTrue(prs[0].0.contains("northstar-app"))
        XCTAssertNil(ConnectedSources.keyword("../invalid"))
        XCTAssertNil(ConnectedSources.keyword("secret token"))
    }

    func testRejectMixedProjectsAcrossProviders() {
        let projects = ["northstar","alder"]
        let raw = "Channel: #northstar-alder (ID: 1)\nText:\n> Private"
        XCTAssertTrue(ConnectedSources.slack(raw,key:"northstar",projects:projects).isEmpty)
        let conflicting = [["url":"https://github.com/alder/northstar/pull/12","title":"Wrong client"]]
        XCTAssertTrue(ConnectedSources.pullRequests(conflicting,key:"northstar",projects:projects).isEmpty)
        let prs = [["url":"https://github.com/other/northstar/pull/42","title":"Wrong owner"],
                   ["url":"https://github.com/org/northstar-alder/pull/12","title":"Ambiguous"]]
        XCTAssertTrue(ConnectedSources.pullRequests(prs,key:"northstar",projects:projects,
                      repositories:["org/northstar","org/northstar-alder"]).isEmpty)
    }

    func testDifferentOwnersCannotSupplySameProject() {
        let origins = ["studio/northstar-os","studio/northstar-ui","unknown/northstar-ui"]
        XCTAssertEqual(ConnectedSources.unambiguous(origins),["studio/northstar-os"])
        XCTAssertTrue(ConnectedSources.unambiguous(["studio/acme-app","other/acme-web"]).isEmpty)
    }

    func testConnectionWhenRequested() throws {
        guard ProcessInfo.processInfo.environment["CHECK_CONNECTIONS"] == "1" else { return }
        let results = try ConnectedSources.calendar(at: Date())
        print("Calendar read OK, \(results.count) event candidates.")
        if let key = ProcessInfo.processInfo.environment["CHECK_PROJECT"] {
            let catalog = ConnectedSources.catalog()
            let names = catalog.compactMap { $0.split(separator:"/").last.map(String.init) }
            let repos = ConnectedSources.unambiguous(catalog.filter { MeetingContext.key(for:String($0.split(separator:"/").last!)) == key })
            print("Catalog count",catalog.count,"Repo matches",repos.count)
            let result = try ConnectedSources.research(key:key,before:Date(),repositories:repos,projects:names)
            print("Source counts",result.documents.filter { $0.0.hasPrefix("Slack") }.count,
                  result.documents.filter { $0.0.hasPrefix("GitHub") }.count, result.documents.count,
                  "Unavailable providers",result.unavailable)
            XCTAssertFalse(result.unavailable.contains("GitHub"))
            XCTAssertFalse(result.unavailable.contains("Slack"))
        }
    }
}
