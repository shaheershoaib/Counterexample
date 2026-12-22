import AppKit
import Engine
import XCTest
@testable import Counterexample

@MainActor
final class MeetingMenuTests: XCTestCase {
    func testMenuGroupsCallsAndOpensTheSelectedLinkThroughGrace() async throws {
        _ = NSApplication.shared
        let desk = Desk(), lifetime = Lifetime(desk:desk)
        var now = Date(), opened: [URL] = []
        let link = try XCTUnwrap(URL(string:"https://meet.google.com/abc-defg-hij"))
        let active = Appointment(title:"Customer review",start:now - 300,end:now + 240,joinURL:link)
        let recent = Appointment(title:"Retro",start:now - 900,end:now - 300,
                                 joinURL:URL(string:"https://zoom.us/j/123456789"))
        let later = Appointment(title:"Daily planning",start:now + 1800,end:now + 2700,joinURL:link,
                                calendarInvite:"https://www.google.com/calendar/event?eid=syntheticToken")
        desk.agendaNow = { now }
        desk.readAgenda = { _ in [later,recent,active] }
        desk.openMeeting = { opened.append($0); return true }
        desk.refreshAgenda(now)
        await desk.agendaTask?.value
        let menu = lifetime.statusMenu(listening:false)
        XCTAssertEqual(menu.items.filter(\.isSectionHeader).map(\.title),["Now","Upcoming","Recently ended"])
        XCTAssertEqual(menu.items.filter { $0.representedObject is Appointment }.map(\.title),
                       [active.title,later.title,recent.title])
        let choice = try XCTUnwrap(menu.items.firstIndex { $0.title == later.title })
        let row = menu.items[choice]
        XCTAssertTrue(row.subtitle?.contains(later.start.formatted(date:.omitted,time:.shortened)) == true)
        XCTAssertTrue(row.subtitle?.contains("in 30m") == true)
        XCTAssertEqual(row.badge?.stringValue,"Join")
        XCTAssertNotNil(row.image)
        XCTAssertTrue(row.accessibilityLabel()?.contains("Join") == true)
        menu.performActionForItem(at:choice)
        XCTAssertEqual(opened,[link])
        now = later.end + 780
        desk.refreshAgenda(now)
        await desk.agendaTask?.value
        let late = lifetime.statusMenu(listening:false)
        let rejoin = try XCTUnwrap(late.items.firstIndex { $0.title == later.title })
        XCTAssertEqual(late.items[rejoin].badge?.stringValue,"Rejoin")
        late.performActionForItem(at:rejoin)
        now = later.end + Appointment.joinGrace
        late.performActionForItem(at:rejoin)
        XCTAssertEqual(opened,[link,link])
        XCTAssertNil(desk.audio.status)
    }

    func testCurrentMeetingNameStillOpensMenuWhenListeningWithoutNextEvent() async throws {
        _ = NSApplication.shared
        let desk = Desk(), now = Date()
        desk.agendaNow = { now }
        desk.readAgenda = { _ in [Appointment(title:"Demo",start:now - 60,end:now + 600)] }
        desk.refreshAgenda(now)
        await desk.agendaTask?.value
        desk.callPrompt = "Zoom"
        XCTAssertNil(desk.nextMeeting)
        for listening in [false,true] {
            let status = MeetingStatus(desk:desk,listening:listening)
            XCTAssertEqual(status.title,(listening ? " Listening" : " Call") + " · Demo · Now")
            XCTAssertTrue(status.hasMeetingName)
            XCTAssertTrue(status.hint.contains("Click the name"))
        }
    }

    func testOpenInviteFromReminderAndMenuNeverJoins() async throws {
        _ = NSApplication.shared
        let desk = Desk(), lifetime = Lifetime(desk:desk), now = Date()
        let invite = "https://www.google.com/calendar/event?eid=syntheticToken"
        let event = Appointment(title:"Planning",start:now + 60,end:now + 600,calendarInvite:invite)
        let video = Appointment(title:"Demo",start:now + 300,end:now + 600,
                                joinURL:URL(string:"https://meet.google.com/abc-defg-hij"),calendarInvite:invite)
        var opened: [URL] = []
        desk.readAgenda = { _ in [event,video] }
        desk.openMeeting = { opened.append($0); return true }
        desk.refreshAgenda(now)
        await desk.agendaTask?.value
        let notice = MeetingReminderPanel(desk:desk,events:desk.meetingReminder)
        XCTAssertEqual(notice.joinButton.title,"Open invite")
        XCTAssertFalse(notice.joinButton.isHidden)
        XCTAssertFalse(notice.canBecomeKey)
        XCTAssertTrue(opened.isEmpty)
        notice.joinButton.performClick(nil)
        XCTAssertTrue(desk.meetingReminder.isEmpty)
        let menu = lifetime.statusMenu(listening:false)
        let action = try XCTUnwrap(menu.items.firstIndex { $0.title == "Planning" && $0.badge?.stringValue == "Open invite" })
        XCTAssertTrue(menu.items.contains { $0.title == "Demo" && $0.badge?.stringValue == "Join" })
        XCTAssertFalse(menu.items.contains { $0.title.contains("syntheticToken") })
        menu.performActionForItem(at:action)
        XCTAssertTrue(desk.joined.isEmpty)
        XCTAssertNil(desk.nextCallEvent)
        desk.toggleDetection()
        menu.performActionForItem(at:action)
        XCTAssertEqual(opened.map(\.absoluteString),[invite,invite])
        XCTAssertNil(desk.audio.status)
    }

    func testNamedAgendaCountdownAndEarlyJoinWithoutAdditionalReads() async throws {
        _ = NSApplication.shared
        let desk = Desk(), lifetime = Lifetime(desk:desk)
        var now = Date(), reads = 0, opened: [URL] = []
        let start = now + 192 * 60
        let first = Appointment(title:"Design review",start:start,end:start + 600,
                                joinURL:URL(string:"https://zoom.us/j/123456789"))
        let second = Appointment(title:"Product planning",start:start,end:start + 1200,
                                 joinURL:URL(string:"https://meet.google.com/abc-defg-hij"))
        let later = Appointment(title:"Client lunch",start:now + 23 * 3600,end:now + 24 * 3600)
        desk.agendaNow = { now }
        desk.openMeeting = { opened.append($0); return true }
        desk.readAgenda = { _ in reads += 1; return [second,later,first] }
        desk.refreshAgenda(now)
        await desk.agendaTask?.value
        let button = NSButton(frame:NSRect(x:0,y:0,width:210,height:24))
        button.isBordered = false
        let status = MeetingStatus(desk:desk,listening:false)
        status.apply(to:button)
        XCTAssertEqual(button.title," Design review · 3h 12m")
        XCTAssertEqual(button.accessibilityLabel(),status.hint)
        XCTAssertTrue(status.hitsName(NSPoint(x:100,y:12),in:button))
        XCTAssertFalse(status.hitsName(NSPoint(x:12,y:12),in:button))
        now += 60
        desk.advanceAgenda(at:now)
        MeetingStatus(desk:desk,listening:false).apply(to:button)
        XCTAssertEqual(button.title," Design review · 3h 11m")
        XCTAssertEqual(reads,1)
        XCTAssertTrue(desk.meetingReminder.isEmpty)
        XCTAssertTrue(desk.meetingCues.isEmpty)
        let menu = lifetime.statusMenu(listening:false)
        XCTAssertEqual(menu.items.filter { $0.badge?.stringValue == "Join" }.count,2)
        XCTAssertTrue(menu.items.contains { $0.title == "Client lunch" && $0.badge?.stringValue == "No link" && !$0.isEnabled })
        let selected = try XCTUnwrap(menu.items.firstIndex { $0.title == "Product planning" && $0.badge?.stringValue == "Join" })
        XCTAssertTrue(menu.items[selected].subtitle?.contains("in 3h 11m") == true)
        menu.performActionForItem(at:selected)
        XCTAssertEqual(opened,[try XCTUnwrap(second.joinURL)])
        let next = lifetime.statusMenu(listening:false)
        let rejoin = try XCTUnwrap(next.items.firstIndex { $0.title == "Product planning" && $0.badge?.stringValue == "Rejoin" })
        XCTAssertTrue(next.items.contains { $0.title == "Design review" && $0.badge?.stringValue == "Join" })
        desk.readAgenda = { _ in [later] }
        desk.refreshAgenda(now)
        await desk.agendaTask?.value
        next.performActionForItem(at:rejoin)
        XCTAssertEqual(opened.count,1)
        XCTAssertEqual(MeetingStatus(desk:desk,listening:false).title," Client lunch · 22h 59m")
        desk.toggleDetection()
        XCTAssertEqual(MeetingStatus(desk:desk,listening:false).title,"")
        XCTAssertNil(desk.audio.status)
    }

    func testQuietReminderAndMenuOpenOnlyTheSelectedCurrentEvent() async throws {
        _ = NSApplication.shared
        let desk = Desk(), lifetime = Lifetime(desk:desk)
        let start = Date() + 60
        let link = try XCTUnwrap(URL(string:"https://meet.google.com/abc-defg-hij"))
        let event = Appointment(title:"Confidential demo",start:start,end:start + 600,joinURL:link)
        var now = start - 60, opened: [URL] = []
        desk.agendaNow = { now }
        desk.readAgenda = { _ in [event] }
        desk.surface = .memory
        desk.openMeeting = { opened.append($0); return true }
        desk.refreshAgenda(now)
        await desk.agendaTask?.value
        let status = MeetingStatus(desk:desk,listening:false)
        XCTAssertEqual(status.title," Confidential demo · 1m")
        XCTAssertTrue(status.hint.contains("Right-click"))
        XCTAssertTrue(status.hint.contains(event.title))
        XCTAssertFalse(status.hint.contains(link.absoluteString))
        let notice = MeetingReminderPanel(desk:desk,events:desk.meetingReminder)
        XCTAssertTrue(notice.styleMask.contains(.nonactivatingPanel))
        XCTAssertFalse(notice.canBecomeKey)
        XCTAssertFalse(notice.canBecomeMain)
        XCTAssertEqual(notice.message.stringValue,"Meeting starts soon")
        XCTAssertEqual(notice.joinButton.title,"Join")
        XCTAssertGreaterThan(notice.frame.width,220)
        XCTAssertGreaterThan(notice.frame.height,48)
        XCTAssertTrue(opened.isEmpty)
        now = start + 60
        desk.advanceAgenda(at:now)
        XCTAssertTrue(desk.meetingReminder.isEmpty)
        XCTAssertEqual(MeetingStatus(desk:desk,listening:false).title," Confidential demo · Now")
        let menu = lifetime.statusMenu(listening:false)
        let action = try XCTUnwrap(menu.items.firstIndex { $0.badge?.stringValue == "Join" })
        menu.performActionForItem(at:action)
        XCTAssertEqual(opened,[link])
        XCTAssertEqual(desk.surface,.memory)
        XCTAssertNil(desk.modal)
        XCTAssertNil(desk.audio.status)
        let stale = lifetime.statusMenu(listening:false)
        let rejoin = try XCTUnwrap(stale.items.firstIndex { $0.badge?.stringValue == "Rejoin" })
        desk.readAgenda = { _ in [] }
        desk.refreshAgenda(now)
        await desk.agendaTask?.value
        stale.performActionForItem(at:rejoin)
        notice.joinButton.performClick(nil)
        XCTAssertEqual(opened,[link])
    }

    func testExplicitReminderJoinUsesFreshLinkAndDismisses() async throws {
        _ = NSApplication.shared
        let desk = Desk(), now = Date()
        let link = try XCTUnwrap(URL(string:"https://zoom.us/j/123456789"))
        let event = Appointment(title:"Demo",start:now + 60,end:now + 600,joinURL:link)
        var opened: [URL] = []
        desk.openMeeting = { opened.append($0); return true }
        desk.readAgenda = { _ in [event] }
        desk.refreshAgenda(now)
        await desk.agendaTask?.value
        let notice = MeetingReminderPanel(desk:desk,events:desk.meetingReminder)
        notice.joinButton.performClick(nil)
        XCTAssertEqual(opened,[link])
        XCTAssertTrue(desk.meetingReminder.isEmpty)
        XCTAssertNil(desk.audio.status)
        XCTAssertNil(desk.modal)
    }

    func testOverlapAndListeningControlsTakePriority() async throws {
        _ = NSApplication.shared
        let desk = Desk(), lifetime = Lifetime(desk:desk), now = Date()
        let events = ["Demo","Design"].map {
            Appointment(title:$0,start:now + 60,end:now + 600,joinURL:URL(string:"https://zoom.us/j/123456789"))
        }
        desk.readAgenda = { _ in events }
        desk.refreshAgenda(now)
        await desk.agendaTask?.value
        let notice = MeetingReminderPanel(desk:desk,events:desk.meetingReminder)
        XCTAssertEqual(notice.message.stringValue,"2 meetings start soon")
        XCTAssertTrue(notice.joinButton.isHidden)
        desk.callPrompt = "Zoom"
        XCTAssertEqual(MeetingStatus(desk:desk,listening:false).title," Call · Demo · 1m")
        XCTAssertEqual(MeetingStatus(desk:desk,listening:true).title," Listening · Demo · 1m")
        let menu = lifetime.statusMenu(listening:true)
        XCTAssertEqual(menu.items.first?.title,"Stop listening")
        XCTAssertEqual(menu.items.filter { $0.badge?.stringValue == "Join" }.count,2)
        desk.toggleDetection()
        XCTAssertEqual(MeetingStatus(desk:desk,listening:false).symbol,"pause.circle")
        XCTAssertFalse(lifetime.statusMenu(listening:false).items.contains { $0.badge?.stringValue == "Join" })
    }
}
