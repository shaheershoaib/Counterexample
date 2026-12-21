import XCTest
@testable import Engine

final class ConnectionTests: XCTestCase {
    private let event = ["summary":"Northstar review","start":"2026-12-10T18:00:00Z","end":"2026-12-10T19:00:00Z"]

    func testCalendarNotesAndTitleCannotCarryJoinSecrets() throws {
        let zoom = "https://us02web.zoom.us/j/123456789?pwd=fictional"
        let row = event.merging(["summary":"Review " + zoom,
                                 "description":"Agenda\nJoin \(zoom)\nPasscode: 01234"]) { $1 }
        let result = try XCTUnwrap(ConnectedSources.events([row]).first)
        XCTAssertEqual(result.title,"Review")
        XCTAssertTrue(result.notes.contains("Agenda"))
        XCTAssertFalse(result.notes.contains("fictional"))
        XCTAssertFalse(result.notes.contains("01234"))
        XCTAssertFalse(MeetingContext.agenda(result).contains("zoom.us"))
    }

    func testDialInCredentialsNeverEnterMeetingContext() {
        let now = Date()
        let item = Appointment(title:"Review (PIN: 456727)",start:now,end:now + 900,
                               notes:"Overview\nDial in with PIN: 456727\nDial-in: +1 555 000 3456\nAccess code: 456727")
        let content = item.title + MeetingContext.agenda(item)
        XCTAssertFalse(content.contains("456727"))
        XCTAssertFalse(content.contains("3456"))
        XCTAssertTrue(content.contains("Overview"))
    }

    func testPrivateAndNonMeetingEventsExcluded() {
        for exclusion in [["visibility":"private"],["visibility":"confidential"],["summary":"Private event"],
                          ["event_type":"workingLocation"],["event_type":"outOfOffice"],["start_date":"2026-12-10"]] {
            XCTAssertTrue(ConnectedSources.events([event.merging(exclusion){$1}]).isEmpty)
        }
    }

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

    func testValidatedMeetingLinksFromCalendarFields() throws {
        let meet = "https://meet.google.com/abc-defg-hij"
        let zoom = "https://us02web.zoom.us/j/123456789?pwd=abc123"
        for link in [meet,zoom,"https://teams.microsoft.com/l/meetup-join/19%3ameeting_example%40thread.v2/0?context=abc",
                     "https://teams.microsoft.com/meet/123456789?p=value","https://app.slack.com/huddle/T12345/C98765",
                     "https://north.webex.com/meet/northstar","https://north.webex.com/north/j.php?MTID=m0123abc"] {
            let row = event.merging(["description":"Join <\(link)>"]) { $1 }
            XCTAssertEqual(ConnectedSources.events([row]).first?.joinURL?.absoluteString,link)
        }
        let row = event.merging(["hangout_link":meet,"location":zoom]) { $1 }
        XCTAssertEqual(ConnectedSources.events([row]).first?.joinURL?.absoluteString,meet)
        XCTAssertEqual(ConnectedSources.events([event.merging(["location":zoom]){$1}]).first?.joinURL?.absoluteString,zoom)
        for link in ["http://zoom.us/j/123456789","https://zoom.us.evil.invalid/j/123456789","https://evil@zoom.us/j/123456789",
                     "https://evilzoom.us/j/123456789","https://meet.google.com/redirect","https://zoom.us:8443/j/123456789",
                     "https://zoom.us/j/123456789/../redirect","https://teams.microsoft.com/l/meetup-join/../evil",
                     "https://app.slack.com/client/T123/C456","https://webex.com/j.php?next=https://wrong.invalid",
                     "https://evil.invalid/?url=https://meet.google.com/abc-defg-hij","file:///tmp/meeting"] {
            let row = event.merging(["description":link]) { $1 }
            XCTAssertNil(ConnectedSources.events([row]).first?.joinURL)
        }
    }

    func testGoogleCalendarInviteIsSeparateFromJoinAndContext() throws {
        let invite = "https://www.google.com/calendar/event?eid=syntheticCalendarToken_1&ctz=America/Chicago"
        let row = event.merging(["url":invite,"description":"Agenda " + invite]) { $1 }
        let result = try XCTUnwrap(ConnectedSources.events([row]).first)
        let plain = try XCTUnwrap(ConnectedSources.events([event.merging(["description":"Agenda"]) { $1 }]).first)
        XCTAssertNotEqual(result,plain)
        XCTAssertNil(result.joinURL)
        XCTAssertEqual(result.inviteURL?.absoluteString,invite)
        XCTAssertEqual(MeetingContext.agenda(result),MeetingContext.agenda(plain))
        XCTAssertEqual(Appointment.schedule([plain,result],at:result.start),[result])
        XCTAssertEqual(Appointment.schedule([result,plain],at:result.start),[result])
        let meet = "https://meet.google.com/abc-defg-hij"
        let video = try XCTUnwrap(ConnectedSources.events([row.merging(["location":meet]) { $1 }]).first)
        XCTAssertEqual(video.actionURL?.absoluteString,meet)
        for pair in [[video,result],[result,video]] {
            XCTAssertEqual(Appointment.schedule(pair,at:result.start),[video])
        }
        let active = Appointment(title:result.title,start:result.start,end:result.end + 60)
        for pair in [[active,result],[result,active]] {
            XCTAssertEqual(Appointment.schedule(pair,at:result.end,grace:Appointment.joinGrace),[active])
        }
    }

    func testInviteMustBeAnEventURLFromGoogleCalendar() throws {
        let suffix = "/calendar/event?eid=example"
        let valid = "https://www.google.com" + suffix
        for link in ["https://www.google.com/calendar/event?eid=","http://www.google.com" + suffix,
                     "https://www.google.com.invalid" + suffix,"https://www.google.com:443" + suffix,
                     "https://user@www.google.com" + suffix,"https://www.google.com/url?eid=example",
                     valid + "&ctz=Other/Invalid",valid + "&ctz=America/Chicago&next=redirect",
                     valid + "#fragment",valid + "&next=external",valid + "&eid=other",valid + "%26next",
                     valid + String(repeating:"X",count:1024),"https://meet.google.com/abc-defg-hij"] {
            let row = event.merging(["url":link]) { $1 }
            XCTAssertNil(try XCTUnwrap(ConnectedSources.events([row]).first).actionURL)
        }
        let text = event.merging(["description":valid,"location":valid,"hangout_link":valid]) { $1 }
        XCTAssertNil(try XCTUnwrap(ConnectedSources.events([text]).first).actionURL)
        let hidden = event.merging(["url":valid,"visibility":"private"]) { $1 }
        XCTAssertTrue(ConnectedSources.events([hidden]).isEmpty)
    }

    func testScheduleHasIndependentDayWindowAndPrefersJoinableDuplicate() throws {
        let a = try XCTUnwrap(ConnectedSources.events([event]).first)
        let now = a.start
        let next = Appointment(title:"Next",start:now+200,end:now+250)
        let joinable = Appointment(title:"Next",start:now+200,end:now+250,joinURL:URL(string:"https://meet.google.com/abc-defg-hij"))
        let all = [next,Appointment(title:"Past",start:now-50,end:now),a,joinable,
                   Appointment(title:"Later",start:now+86400,end:now+87000),
                   Appointment(title:"Broken",start:now+100,end:now+50)]
        XCTAssertEqual(Appointment.schedule(all,at:now),[a,joinable])
        XCTAssertEqual(Appointment.current(all,at:now),[a])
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
        let results = try ConnectedSources.calendar(at: Date(),upcoming:true)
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
