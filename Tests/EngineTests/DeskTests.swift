import XCTest
import CryptoKit
import LocalAuthentication
import Security
@testable import Engine
@testable import Counterexample

final class DeskTests: XCTestCase {
    @MainActor func testOnlyAuthorizedCodexLiveCanPrepareTheSelectedModel() {
        let settings = ReviewSettings()
        XCTAssertNil(settings.codexPreparation)
        settings.liveEnabled = true
        XCTAssertEqual(settings.codexPreparation?.model,"gpt-6.2-sol")
        XCTAssertEqual(settings.codexPreparation?.parallel,true)
        settings.search = .off
        XCTAssertNil(settings.codexPreparation)
        settings.model = "fictional-model"
        settings.liveEnabled = true
        XCTAssertEqual(settings.codexPreparation?.model,"fictional-model")
        XCTAssertEqual(settings.codexPreparation?.parallel,false)
        settings.search = .preview
        settings.liveEnabled = true
        XCTAssertNil(settings.codexPreparation)
        settings.search = .automatic
        settings.provider = .openAI
        settings.key = "fictional-model"
        settings.liveEnabled = true
        XCTAssertNil(settings.codexPreparation)
        settings.provider = .codex
        settings.liveEnabled = true
        XCTAssertNil(settings.codexPreparation,"Never pass a pasted API key during preparation")
        settings.model = ""
        settings.liveEnabled = true
        XCTAssertEqual(settings.codexPreparation?.model,"gpt-6.2-sol")
        settings.endMeeting()
        XCTAssertNil(settings.codexPreparation)
    }

    @MainActor func testQueuedSnapshotCannotRestoreADeletionOrReverseAnEdit() throws {
        for operation in ["delete","rename","assign","move"] {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let folder = root.appendingPathComponent("History"), held = root.appendingPathComponent("Held")
            defer { try? FileManager.default.removeItem(at:root) }
            let desk = Desk(), archive = HistoryStore(directory:folder,key:SymmetricKey(size:.bits256))
            desk.openHistory(archive)
            desk.hear("First turn.",speaker:.others,voice:1)
            let id = desk.current.id, first = try XCTUnwrap(desk.current.turns.first)
            XCTAssertTrue(desk.currentSaved)
            try FileManager.default.moveItem(at:folder,to:held)
            try Data().write(to:folder)
            desk.hear("Unsaved turn.",speaker:.others,voice:2)
            var expected = desk.current
            desk.reset()
            XCTAssertEqual(desk.pendingCount,1)
            try FileManager.default.removeItem(at:folder)
            try FileManager.default.moveItem(at:held,to:folder)
            switch operation {
            case "delete": desk.deleteMeeting(id)
            case "rename":
                desk.rename(id,voice:1,name:"Alex")
                expected.names[1] = "Alex"
            case "assign":
                desk.assign(id,turn:first.id,voice:3)
                expected.turns[0].voice = 3
            default:
                desk.move(id,to:"custom:demo")
                expected.project = "custom:demo"
            }
            XCTAssertEqual(desk.pendingCount,0)
            desk.retryPendingSaves()
            XCTAssertEqual(try archive.load(),operation == "delete" ? [] : [expected])
        }
    }

    @MainActor func testMemoryWaitsForConsentThenOnlyTriesSilentlyOnSameBuild() async throws {
        let name = UUID().uuidString, build = Data([1,2,3])
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        let defaults = try XCTUnwrap(UserDefaults(suiteName:name))
        defer { defaults.removePersistentDomain(forName:name); try? FileManager.default.removeItem(at:root) }
        let key = SymmetricKey(size:.bits256), prior = Conversation()
        try HistoryStore(directory:root,key:key).save(prior)
        let archive = HistoryStore(directory:root), desk = Desk(defaults:defaults)
        var calls = 0
        archive.readKey = { _ in
            XCTAssertFalse(Thread.isMainThread)
            calls += 1
            return calls == 1 ? (errSecUserCanceled,nil) : (errSecSuccess,key.withUnsafeBytes { Data($0) })
        }
        desk.startHistory(archive,buildID:build)
        XCTAssertEqual(desk.memoryState,.locked)
        XCTAssertNil(desk.historyTask)
        desk.unlockMemory()
        desk.unlockMemory()
        await desk.historyTask?.value
        XCTAssertEqual(desk.historyError,"Unlock cancelled.")
        desk.hear("Retained until unlock.")
        desk.reset()
        desk.retaining = false
        desk.hear("Do not save this.")
        desk.reset()
        desk.hear("Active retained meeting.")
        desk.draft = "Still typing"
        XCTAssertEqual(calls,1)
        XCTAssertTrue(desk.records.isEmpty)
        desk.unlockMemory()
        await desk.historyTask?.value
        XCTAssertEqual(calls,2)
        XCTAssertEqual(desk.memoryState,.ready)
        XCTAssertTrue(desk.historyError.isEmpty)
        XCTAssertEqual(desk.draft,"Still typing")
        let records = try archive.load()
        XCTAssertEqual(records.count,3)
        XCTAssertTrue(records.contains(prior))
        XCTAssertTrue(records.contains(desk.current))
        XCTAssertTrue(records.contains { $0.matches("Retained until unlock") })
        XCTAssertFalse(records.contains { $0.matches("Do not save") })

        let denied = HistoryStore(directory:root)
        denied.readKey = { query in
            let context = query[kSecUseAuthenticationContext as String] as? LAContext
            XCTAssertTrue(context?.interactionNotAllowed == true)
            calls += 1
            return (errSecInteractionNotAllowed,nil)
        }
        let changed = Desk(defaults:defaults)
        changed.startHistory(denied,buildID:Data([4,5]))
        XCTAssertNil(changed.historyTask)
        let next = Desk(defaults:defaults)
        next.startHistory(denied,buildID:build)
        await next.historyTask?.value
        XCTAssertEqual(next.memoryState,.locked)
        next.hear("No extra prompts")
        next.reset()
        next.hear("Still no prompts")
        let later = Desk(defaults:defaults)
        later.startHistory(denied,buildID:build)
        XCTAssertNil(later.historyTask)
        XCTAssertEqual(calls,3)
        XCTAssertEqual(try archive.load(),records)
    }

    @MainActor func testSlowMemoryUnlockKeepsLiveResponsiveAndSkipsMemoryOff() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let desk = Desk(), archive = HistoryStore(directory:root)
        let started = expectation(description:"Synthetic Keychain pending"), resume = DispatchSemaphore(value:0)
        archive.readKey = { _ in
            started.fulfill()
            XCTAssertEqual(resume.wait(timeout:.now() + 3),.success)
            return (errSecSuccess,Data(count:32))
        }
        desk.startHistory(archive,buildID:nil)
        desk.unlockMemory()
        await fulfillment(of:[started],timeout:2)
        XCTAssertEqual(desk.memoryState,.opening)
        desk.manual = true
        desk.retaining = false
        desk.hear("Stay private.")
        desk.draft = "Do not clear"
        desk.unlockMemory()
        resume.signal()
        await desk.historyTask?.value
        XCTAssertEqual(desk.memoryState,.ready)
        XCTAssertFalse(desk.retaining)
        XCTAssertEqual(desk.draft,"Do not clear")
        XCTAssertEqual(desk.meeting.turns.last?.text,"Stay private.")
        XCTAssertTrue(try archive.load().isEmpty)
    }

    @MainActor func testAuthorizedCopyOpensCallEarlyAndRejoinsUntilRefresh() async throws {
        let desk = Desk(), start = Date()
        let link = try XCTUnwrap(URL(string:"https://meet.google.com/abc-defg-hij"))
        let remote = Appointment(title:"Demo",start:start,end:start + 1200,
                                 calendarInvite:"https://www.google.com/calendar/event?eid=synthetic",calendarUID:"id")
        let local = Appointment(title:"Demo",start:start,end:start + 1200,joinURL:link,calendarUID:"id")
        var now = start - 3600, opened = [URL]()
        desk.agendaNow = { now }
        desk.openMeeting = { opened.append($0); return true }
        desk.readAgenda = { _ in Appointment.resolvingCalls([remote]) { [local] } }
        desk.refreshAgenda(now)
        await desk.agendaTask?.value
        let call = try XCTUnwrap(desk.agenda.first)
        XCTAssertEqual(desk.joinLabel(call),"Join")
        desk.join(call)
        let other = Appointment(title:"Demo",start:start,end:start + 1200,joinURL:link,calendarUID:"other")
        XCTAssertEqual(desk.joinLabel(other),"Join")
        now = start + 900
        desk.refreshAgenda(now)
        await desk.agendaTask?.value
        XCTAssertEqual(desk.joinLabel(call),"Rejoin")
        desk.join(call)
        desk.readAgenda = { _ in Appointment.resolvingCalls([remote]) { [] } }
        desk.refreshAgenda(now)
        await desk.agendaTask?.value
        desk.join(call)
        XCTAssertEqual(opened,[link,link])
        XCTAssertEqual(desk.agenda,[remote])
        XCTAssertEqual(desk.joinLabel(remote),"Open invite")
    }

    @MainActor func testOpenInvitePreservesCallStateAndRejectsRevocationOrExpiry() async throws {
        let desk = Desk(), end = Date()
        let invite = "https://www.google.com/calendar/event?eid=syntheticToken"
        let event = Appointment(title:"Planning",start:end - 600,end:end,calendarInvite:invite)
        let changed = Appointment(title:event.title,start:event.start,end:end,calendarInvite:invite + "2")
        var now = end + 840, opened: [URL] = []
        desk.agendaNow = { now }
        desk.readAgenda = { _ in [event] }
        desk.openMeeting = { opened.append($0); return false }
        desk.refreshAgenda(now)
        await desk.agendaTask?.value
        XCTAssertEqual(desk.meetingCues.first?.phase,.recent)
        desk.join(event)
        XCTAssertEqual(desk.agendaStatus,"Could not open the calendar invite.")
        XCTAssertTrue(desk.joined.isEmpty)
        desk.openMeeting = { opened.append($0); return true }
        desk.checking = true
        let current = Appointment(title:"Current",start:now - 60,end:now + 60)
        desk.choices = [current]
        desk.appointment = current
        desk.join(event)
        XCTAssertTrue(desk.agendaStatus.isEmpty)
        XCTAssertEqual(desk.joinLabel(event),"Open invite")
        XCTAssertNil(desk.nextCallEvent)
        XCTAssertTrue(desk.checking)
        XCTAssertTrue(desk.joined.isEmpty)
        XCTAssertEqual(desk.appointment,current)
        XCTAssertEqual(desk.choices,[current])
        XCTAssertNil(desk.audio.status)
        desk.readAgenda = { _ in [changed] }
        desk.refreshAgenda(now)
        desk.join(event)
        await desk.agendaTask?.value
        desk.join(event)
        now = end + Appointment.joinGrace
        desk.join(changed)
        desk.advanceAgenda(at:now)
        XCTAssertTrue(desk.agenda.isEmpty)
        XCTAssertEqual(opened.map(\.absoluteString),[invite,invite])
    }

    @MainActor func testUnusedJoinCannotBlockALaterMeeting() async {
        for manual in [true,false] {
            let desk = Desk()
            var now = Date()
            let future = Appointment(title:"Future",start:now + 12000,end:now + 12600,
                                     joinURL:URL(string:"https://zoom.us/j/987654321"))
            let current = Appointment(title:"Design",start:now + 3550,end:now + 4200)
            desk.agendaNow = { now }
            desk.readAgenda = { _ in [future,current] }
            desk.openMeeting = { $0 == future.joinURL }
            desk.refreshAgenda(now)
            await desk.agendaTask?.value
            desk.join(future)
            now += 3600
            if manual { desk.checkCalendar() } else {
                desk.observe("Teams",now:now)
                now += 3
                desk.observe("Teams",now:now)
            }
            await desk.calendarTask?.value
            XCTAssertEqual(desk.appointment,current)
            XCTAssertEqual(desk.joinLabel(future),"Rejoin")
        }
    }

    @MainActor func testDetectionCrossingGraceCutoffDoesNotFallbackToUnrelatedEvent() async {
        let desk = Desk()
        var now = Date()
        let unrelated = Appointment(title:"Design",start:now - 60,end:now + 600)
        let target = Appointment(title:"Planning",start:now - 1200,end:now - 899,
                                 joinURL:URL(string:"https://zoom.us/j/987654321"))
        desk.agendaNow = { now }
        desk.readAgenda = { _ in [unrelated,target] }
        desk.openMeeting = { $0 == target.joinURL }
        desk.refreshAgenda(now)
        await desk.agendaTask?.value
        desk.join(target)
        now += 3
        desk.observe("Zoom",now:now)
        desk.advanceAgenda(at:now)
        XCTAssertEqual(desk.agenda,[unrelated])
        now += 3
        desk.observe("Zoom",now:now)
        await desk.calendarTask?.value
        XCTAssertEqual(desk.client,"Zoom")
        XCTAssertNil(desk.appointment)
    }

    @MainActor func testOpeningDuringPendingCheckSuppressesLateAutomaticSelection() async {
        let desk = Desk(), now = Date()
        let unrelated = Appointment(title:"Design",start:now - 60,end:now + 600)
        let target = Appointment(title:"Planning",start:now + 1200,end:now + 1800,
                                 joinURL:URL(string:"https://zoom.us/j/987654321"))
        desk.readAgenda = { _ in [unrelated,target] }
        desk.openMeeting = { $0 == target.joinURL }
        desk.refreshAgenda(now)
        await desk.agendaTask?.value
        desk.observe("Zoom",now:now)
        desk.observe("Zoom",now:now + 3)
        XCTAssertTrue(desk.checking)
        desk.join(target)
        await desk.calendarTask?.value
        XCTAssertFalse(desk.checking)
        XCTAssertNil(desk.appointment)
        XCTAssertEqual(desk.client,"Zoom")
    }

    @MainActor func testFailedOpenNeverStealsTheFollowingCallMatch() async {
        let desk = Desk(), now = Date()
        let active = Appointment(title:"Design",start:now - 60,end:now + 600)
        let target = Appointment(title:"Planning",start:now + 1200,end:now + 1800,
                                 joinURL:URL(string:"https://zoom.us/j/987654321"))
        desk.readAgenda = { _ in [active,target] }
        desk.openMeeting = { _ in false }
        desk.refreshAgenda(now)
        await desk.agendaTask?.value
        desk.join(target)
        desk.observe("Zoom",now:now)
        desk.observe("Zoom",now:now + 3)
        await desk.calendarTask?.value
        XCTAssertEqual(desk.appointment,active)
        XCTAssertEqual(desk.joinLabel(target),"Join")
    }

    @MainActor func testExplicitOpenNeverAttachesAnotherCurrentMeeting() async {
        for offset in [-700.0,120.0] {
            let desk = Desk(), now = Date()
            let unrelated = Appointment(title:"Design",start:now - 600,end:now + 600,notes:"Other client",
                                        joinURL:URL(string:"https://zoom.us/j/123456789"))
            let target = Appointment(title:"Planning",start:now + offset,end:now + offset + 600,
                                     joinURL:URL(string:"https://zoom.us/j/987654321"))
            desk.agendaNow = { now }
            desk.readAgenda = { _ in [unrelated,target] }
            desk.openMeeting = { $0 == target.joinURL }
            desk.refreshAgenda(now)
            await desk.agendaTask?.value
            desk.join(target)
            desk.observe("Zoom",now:now)
            desk.observe("Zoom",now:now + 3)
            await desk.calendarTask?.value
            XCTAssertEqual(desk.client,"Zoom")
            XCTAssertNil(desk.appointment)
            XCTAssertTrue(desk.foundSources.isEmpty)
            XCTAssertTrue(desk.choices.isEmpty)
            XCTAssertEqual(desk.joinLabel(unrelated),"Join")
            XCTAssertEqual(desk.joinLabel(target),"Rejoin")
        }
    }

    @MainActor func testExplicitOpenPreservesCurrentCallUntilTransferAndSelectsOnlyChosenOverlap() async {
        let desk = Desk(), now = Date()
        let first = Appointment(title:"Design",start:now - 600,end:now + 600,notes:"Other client")
        let target = Appointment(title:"Planning",start:now - 300,end:now + 300,notes:"Selected client",
                                 joinURL:URL(string:"https://zoom.us/j/987654321"))
        desk.readAgenda = { _ in [first] }
        desk.openMeeting = { $0 == target.joinURL }
        desk.observe("Teams",now:now)
        desk.observe("Teams",now:now + 3)
        await desk.calendarTask?.value
        XCTAssertEqual(desk.appointment,first)
        desk.readAgenda = { _ in [first,target] }
        desk.refreshAgenda(now)
        await desk.agendaTask?.value
        desk.join(target)
        XCTAssertEqual(desk.client,"Teams")
        XCTAssertEqual(desk.appointment,first)
        XCTAssertFalse(desk.ended)
        desk.observe("Zoom",now:now + 6)
        desk.observe("Zoom",now:now + 9)
        await desk.calendarTask?.value
        XCTAssertEqual(desk.client,"Zoom")
        XCTAssertEqual(desk.appointment,target)
        XCTAssertTrue(desk.choices.isEmpty)
        XCTAssertFalse(desk.foundSources.contains { $0.1.contains("Other client") })
    }

    @MainActor func testOverlapChangesAndExpiryInvalidateEarlierMenuActions() async {
        let desk = Desk()
        var now = Date()
        let first = Appointment(title:"Design",start:now - 60,end:now + 100,notes:"Stale")
        let second = Appointment(title:"Planning",start:now - 60,end:now + 60)
        desk.readAgenda = { _ in [first,second] }
        desk.agendaNow = { now }
        desk.checkCalendar()
        await desk.calendarTask?.value
        XCTAssertEqual(desk.choices,[first,second])
        desk.readAgenda = { _ in [second] }
        desk.refreshAgenda(now)
        await desk.agendaTask?.value
        XCTAssertEqual(desk.choices,[second])
        desk.selectEvent(first)
        XCTAssertNil(desk.appointment)
        now += 60
        desk.selectEvent(second)
        XCTAssertNil(desk.appointment)
        desk.advanceAgenda(at:now)
        XCTAssertTrue(desk.choices.isEmpty)
        XCTAssertTrue(desk.foundSources.isEmpty)
    }

    @MainActor func testTypedDraftSurvivesScheduledEndWithoutKeepingOldAgenda() async {
        let desk = Desk(), now = Date()
        let event = Appointment(title:"Design",start:now - 60,end:now + 60,notes:"Previous client")
        desk.readAgenda = { _ in [event] }
        desk.observe("Zoom",now:now)
        desk.observe("Zoom",now:now + 3)
        await desk.calendarTask?.value
        XCTAssertEqual(desk.appointment,event)
        desk.manual = true
        desk.draft = "My notes"
        desk.manualSources = [("Notes","Keep these")]
        desk.observe("Zoom",now:event.end)
        XCTAssertEqual(desk.draft,"My notes")
        XCTAssertTrue(desk.manual)
        XCTAssertNil(desk.appointment)
        XCTAssertTrue(desk.foundSources.isEmpty)
        XCTAssertEqual(desk.manualSources.first?.1,"Keep these")
    }

    @MainActor func testCurrentCalendarEntryWinsOverGraceDuplicateRegardlessOfOrderOrLink() async {
        let now = Date()
        let old = Appointment(title:"Design",start:now - 600,end:now - 50,joinURL:URL(string:"https://zoom.us/j/123456789"))
        for url in [URL(string:"https://zoom.us/j/987654321"),nil] {
            let active = Appointment(title:old.title,start:old.start,end:now + 60,joinURL:url)
            for events in [[old,active],[active,old]] {
                let desk = Desk()
                desk.readAgenda = { _ in events }
                desk.openMeeting = { _ in XCTFail("Stale duplicate opened"); return false }
                desk.refreshAgenda(now)
                await desk.agendaTask?.value
                XCTAssertEqual(desk.agenda,[active])
                XCTAssertEqual(Appointment.current(desk.agenda,at:now),[active])
                desk.join(old)
            }
        }
    }

    @MainActor func testDelayedAgendaAfterStartSkipsReminderAndRejectsExpiredCache() async {
        let desk = Desk(), start = Date() + 60
        let event = Appointment(title:"Demo",start:start,end:start + 1200,joinURL:URL(string:"https://zoom.us/j/123456789"))
        var now = start - 60
        desk.agendaNow = { now }
        desk.openMeeting = { _ in XCTFail("Expired calendar"); return false }
        desk.readAgenda = { _ in now = start + 5; return [event] }
        desk.refreshAgenda(now)
        await desk.agendaTask?.value
        XCTAssertTrue(desk.meetingReminder.isEmpty)
        XCTAssertEqual(desk.meetingCues.first?.phase,.current)
        now = start + 300
        desk.join(event)
        desk.readAgenda = { _ in now += 360; return [event] }
        desk.refreshAgenda(now)
        await desk.agendaTask?.value
        XCTAssertTrue(desk.agenda.isEmpty)
        XCTAssertTrue(desk.meetingCues.isEmpty)
    }

    @MainActor func testReminderOnceThenLateJoinAndRejoinWithoutChangingDraft() async throws {
        let desk = Desk(), start = Date() + 150
        let link = try XCTUnwrap(URL(string:"https://meet.google.com/abc-defg-hij"))
        let event = Appointment(title:"Review",start:start,end:start + 1800,joinURL:link)
        var now = start - 150, opens: [URL] = [], reads = 0
        desk.agendaNow = { now }
        desk.readAgenda = { _ in reads += 1; return [event] }
        desk.openMeeting = { opens.append($0); return true }
        desk.manual = true
        desk.draft = "Keep this"
        desk.surface = .check
        desk.refreshAgenda(now)
        await desk.agendaTask?.value
        XCTAssertTrue(desk.meetingCues.isEmpty)
        now = start - 120
        desk.advanceAgenda(at:now)
        XCTAssertEqual(desk.meetingReminder,[event])
        XCTAssertEqual(desk.meetingCues.first?.phase,.soon)
        desk.meetingReminder = []
        desk.advanceAgenda(at:now + 3)
        XCTAssertEqual(reads,1)
        desk.refreshAgenda(now)
        await desk.agendaTask?.value
        XCTAssertTrue(desk.meetingReminder.isEmpty)
        XCTAssertTrue(opens.isEmpty)
        now = start + 60
        desk.advanceAgenda(at:now)
        XCTAssertEqual(desk.meetingCues.first?.phase,.current)
        XCTAssertEqual(desk.joinLabel(event),"Join")
        desk.join(event)
        XCTAssertEqual(desk.joinLabel(event),"Rejoin")
        desk.join(event)
        XCTAssertEqual(opens,[link,link])
        XCTAssertEqual(desk.draft,"Keep this")
        XCTAssertEqual(desk.surface,.check)
        XCTAssertNil(desk.audio.status)
        XCTAssertNil(desk.modal)
        XCTAssertNil(desk.client)
        XCTAssertNil(desk.appointment)
    }

    @MainActor func testReminderFollowsOverlapsPauseAndChangedLinks() async throws {
        let desk = Desk(), now = Date()
        let event = Appointment(title:"Demo",start:now + 90,end:now + 300,joinURL:URL(string:"https://zoom.us/j/123456789"))
        let changed = Appointment(title:"Demo",start:event.start,end:event.end,joinURL:URL(string:"https://zoom.us.example.com/j/123456789"))
        let second = Appointment(title:"Sync",start:event.start,end:event.end)
        desk.agendaNow = { now }
        desk.openMeeting = { _ in XCTFail("Obsolete meeting link"); return false }
        desk.readAgenda = { _ in [event,second,event] }
        desk.refreshAgenda(now)
        await desk.agendaTask?.value
        XCTAssertEqual(desk.meetingReminder,[event,second])
        desk.readAgenda = { _ in [changed] }
        desk.refreshAgenda(now)
        await desk.agendaTask?.value
        XCTAssertTrue(desk.meetingReminder.isEmpty)
        XCTAssertEqual(desk.meetingCues.map(\.event),[changed])
        XCTAssertNil(desk.joinLabel(changed))
        desk.join(event)
        desk.join(changed)
        desk.readAgenda = { _ in [event] }
        desk.refreshAgenda(now)
        let old = desk.agendaTask
        desk.toggleDetection()
        await old?.value
        XCTAssertTrue(desk.meetingCues.isEmpty)
        XCTAssertTrue(desk.meetingReminder.isEmpty)
        desk.join(event)
        desk.toggleDetection()
        desk.refreshAgenda(now)
        await desk.agendaTask?.value
        XCTAssertTrue(desk.meetingReminder.isEmpty)
        XCTAssertEqual(desk.joinLabel(event),"Join")
    }

    @MainActor func testDetectedCallMatchedLateCanRejoinUntilGraceEnds() async {
        let desk = Desk(), end = Date() + 60
        let event = Appointment(title:"Design",start:end - 1200,end:end,joinURL:URL(string:"https://zoom.us/j/123456789"))
        var now = end - 60, opens = 0
        desk.agendaNow = { now }
        desk.readAgenda = { _ in [event] }
        desk.openMeeting = { _ in opens += 1; return true }
        desk.observe("Zoom",now:now - 3)
        desk.observe("Zoom",now:now)
        await desk.calendarTask?.value
        XCTAssertEqual(desk.appointment,event)
        XCTAssertTrue(desk.meetingReminder.isEmpty)
        desk.finishCall()
        XCTAssertTrue(desk.ended)
        XCTAssertNil(desk.appointment)
        XCTAssertEqual(desk.joinLabel(event),"Rejoin")
        desk.reset()
        now = end + 899
        desk.refreshAgenda(now)
        await desk.agendaTask?.value
        XCTAssertEqual(desk.meetingCues.first?.phase,.recent)
        XCTAssertTrue(Appointment.current(desk.agenda,at:now).isEmpty)
        XCTAssertEqual(desk.joinLabel(event),"Rejoin")
        desk.join(event)
        now = end + 900
        desk.join(event)
        desk.advanceAgenda(at:now)
        XCTAssertEqual(opens,1)
        XCTAssertTrue(desk.meetingCues.isEmpty)
        XCTAssertTrue(desk.agenda.isEmpty)
    }

    @MainActor func testRecentlyEndedMeetingRemainsJoinableOnlyWhileStillListed() async throws {
        let desk = Desk(), now = Date()
        let link = try XCTUnwrap(URL(string:"https://meet.google.com/abc-defg-hij"))
        let event = Appointment(title:"Design",start:now - 1800,end:now - 840,joinURL:link)
        var opened: [URL] = []
        desk.openMeeting = { opened.append($0); return true }
        desk.readAgenda = { _ in [event] }
        desk.refreshAgenda(now)
        await desk.agendaTask?.value
        XCTAssertEqual(desk.agenda,[event])
        desk.join(event)
        XCTAssertEqual(opened,[link])
        desk.readAgenda = { _ in [] }
        desk.refreshAgenda(now)
        await desk.agendaTask?.value
        desk.join(event)
        XCTAssertEqual(opened,[link])
        XCTAssertNil(desk.audio.status)
    }

    @MainActor func testLivePromptIsVisibleWhileTypingAndPreservesTheSession() {
        let desk = Desk(), now = Date()
        desk.manual = true
        desk.retaining = false
        desk.draft = "Do not erase"
        desk.surface = .check
        desk.observe("Zoom",now:now)
        XCTAssertNil(desk.callPrompt)
        desk.observe("Zoom",now:now.addingTimeInterval(3))
        XCTAssertEqual(desk.callPrompt,"Zoom")
        XCTAssertNil(desk.client)
        XCTAssertNil(desk.audio.status)
        XCTAssertEqual(desk.draft,"Do not erase")
        desk.dismissPrompt()
        desk.observe("Zoom",now:now.addingTimeInterval(6))
        XCTAssertNil(desk.callPrompt)
        XCTAssertEqual(desk.draft,"Do not erase")
    }

    @MainActor func testChangingCallOrLosingSignalPreservesTypedWork() {
        for drops in [false,true] {
            let desk = Desk(), now = Date()
            desk.readAgenda = { _ in [] }
            desk.observe("Zoom",now:now)
            desk.observe("Zoom",now:now + 3)
            XCTAssertEqual(desk.client,"Zoom")
            desk.dismissPrompt()
            desk.manual = true
            desk.retaining = false
            desk.hear("We always approve orders.")
            desk.draft = "Keep these edits"
            if drops {
                desk.observe(nil,now:now + 6)
                desk.observe(nil,now:now + 15)
            }
            desk.observe("Teams",now:now + 18)
            desk.observe("Teams",now:now + 21)
            XCTAssertNil(desk.client)
            XCTAssertEqual(desk.callPrompt,"Teams")
            desk.dismissPrompt()
            XCTAssertFalse(desk.ended)
            XCTAssertTrue(desk.manual)
            XCTAssertEqual(desk.draft,"Keep these edits")
            XCTAssertEqual(desk.meeting.history,["We always approve orders."])
            desk.cancelLookups()
        }
    }

    @MainActor func testDetectedCallOffersExplicitSwitchInsteadOfReplacingTypedMeeting() {
        let desk = Desk(), now = Date()
        desk.manual = true
        desk.holdContext = true
        desk.retaining = false
        desk.hear("Do we have the wrong phone field?")
        desk.observe("Slack",now:now)
        desk.observe("Slack",now:now.addingTimeInterval(3))
        XCTAssertTrue(desk.manual)
        XCTAssertEqual(desk.meeting.turns.count,1)
        XCTAssertEqual(desk.callPrompt,"Slack")
        desk.readAgenda = { _ in [] }
        desk.openDetectedCall()
        XCTAssertEqual(desk.client,"Slack")
        XCTAssertEqual(desk.modal,.listen)
        XCTAssertFalse(desk.manual)
        XCTAssertTrue(desk.meeting.turns.isEmpty)
        XCTAssertNil(desk.audio.status)
        desk.cancelLookups()
    }

    @MainActor func testAgendaRefreshAndJoiningNeverStartCapture() async throws {
        let desk = Desk(), now = Date()
        let link = try XCTUnwrap(URL(string:"https://meet.google.com/abc-defg-hij"))
        let event = Appointment(title:"Design",start:now.addingTimeInterval(300),end:now.addingTimeInterval(900),joinURL:link)
        var opened: URL?
        desk.openMeeting = { opened = $0; return true }
        desk.readAgenda = { _ in [event] }
        desk.refreshAgenda(now)
        for _ in 0..<60 where desk.loadingAgenda { try await Task.sleep(for:.milliseconds(5)) }
        XCTAssertEqual(desk.agenda,[event])
        XCTAssertNil(desk.appointment)
        XCTAssertNil(opened)
        desk.join(event)
        XCTAssertEqual(opened,link)
        XCTAssertNil(desk.audio.status)
        XCTAssertNil(desk.client)
        XCTAssertTrue(desk.records.isEmpty)
        desk.toggleDetection()
        XCTAssertTrue(desk.agenda.isEmpty)
        opened = nil
        desk.join(event)
        XCTAssertNil(opened)
    }

    @MainActor func testTypedMeetingDoesNotForceAChallengeForEachLine() throws {
        let desk = Desk()
        desk.holdContext = true
        desk.retaining = false
        @MainActor func add(_ text: String) { desk.draft = text; desk.submit() }
        add("One moment.")
        XCTAssertNil(desk.meeting.cue)
        let claim = "Sam took 4 hours to make UI changes on a prototype so real apps should be just as fast."
        add(claim)
        let question = try XCTUnwrap(desk.meeting.cue?.question)
        let material = desk.liveMaterial
        add(question)
        XCTAssertFalse(material.valid())
        XCTAssertNil(desk.meeting.cue)
        let response = "Sam said oh I did this on the prototype environment."
        add(response)
        let follow = try XCTUnwrap(desk.meeting.cue)
        XCTAssertEqual(follow.kind,"Follow-up")
        XCTAssertTrue(follow.question.contains("real app"))
        XCTAssertTrue(desk.livePreview.contains(claim))
        XCTAssertTrue(desk.livePreview.contains(question))
        XCTAssertTrue(desk.livePreview.contains(response))
        XCTAssertEqual(desk.meeting.turns.count,4)
        desk.reset()
        XCTAssertTrue(desk.livePreview.isEmpty)
    }

    @MainActor func testReplyReasoningUsesTheConversationAndCannotOverwriteANewTopic() async throws {
        let desk = Desk()
        desk.holdContext = true
        desk.retaining = false
        desk.models.provider = .apple
        var observed: Meeting.Exchange?
        desk.evaluateReply = { exchange, _ in
            observed = exchange
            try? await Task.sleep(for:.milliseconds(60))
            return Coach.Reply("No further objection",resolved:true)
        }
        desk.hear("The prototype took 4 hours so production should be easy.",speaker:.others)
        let question = try XCTUnwrap(desk.meeting.cue?.question)
        desk.asked()
        desk.hear("Oh I did this on the prototype environment.",speaker:.others)
        for _ in 0..<100 where observed == nil { try await Task.sleep(for:.milliseconds(5)) }
        XCTAssertTrue(observed?.claim.contains("4 hours") == true)
        XCTAssertEqual(observed?.question,question)
        XCTAssertTrue(observed?.reply?.contains("prototype environment") == true)
        XCTAssertTrue(desk.meeting.exchange?.explanation.contains("testing") == true)
        desk.hear("Why are we using the wrong phone field?",speaker:.others)
        try await Task.sleep(for:.milliseconds(100))
        XCTAssertNil(desk.meeting.exchange)
        XCTAssertEqual(desk.meeting.cue?.kind,"Field mapping")
        XCTAssertFalse(desk.livePreview.contains("4 hours"))
    }

    @MainActor func testReviewFollowsTheProjectAndPrototypeAcrossTurns() {
        let desk = Desk()
        desk.retaining = false
        var prior = Conversation()
        prior.project = "custom:birch"
        desk.records = [prior]
        desk.hear("The Birch prototype handles order edits.",speaker:.others)
        XCTAssertEqual(desk.current.project,"custom:birch")
        let start = Date()
        desk.hear("It took four hours to make those edits.",speaker:.others)
        let elapsed = -start.timeIntervalSinceNow * 1000
        print("Live prototype question after text arrived in \(elapsed) ms")
        XCTAssertLessThan(elapsed,150)
        XCTAssertEqual(desk.meeting.cue?.kind,"Prototype estimate")
        XCTAssertTrue(desk.livePreview.contains("real API"))
        XCTAssertTrue(desk.livePreview.contains("permission checks"))
        XCTAssertTrue(desk.livePreview.contains("Birch prototype"))
        XCTAssertTrue(desk.livePreview.contains("Claim\nIt took four hours"))
    }

    @MainActor func testReviewKeepsClaimAfterLongPriorTurn() {
        let desk = Desk()
        desk.meeting.hear(String(repeating:"Planning. ",count:240))
        desk.meeting.hear("The prototype took four hours.",force:true)
        let first = desk.livePreview
        let original = desk.liveMaterial
        XCTAssertTrue(first.contains("Claim\nThe prototype took four hours."))
        XCTAssertTrue(first.contains("Planning."))
        desk.meeting.hear("The prototype took six hours.",force:true)
        XCTAssertTrue(desk.livePreview.contains("Claim\nThe prototype took six hours."))
        XCTAssertNotEqual(first,desk.livePreview)
        XCTAssertFalse(original.valid())
        let changed = desk.liveMaterial
        desk.clearSources()
        XCTAssertFalse(changed.valid())
    }

    @MainActor func testReviewRejectsOtherProviderKeyInOutgoingFields() async {
        let settings = ReviewSettings()
        settings.provider = .openAI
        settings.key = " open-test "
        settings.provider = .anthropic
        settings.key = "claude-test"
        let run = ReviewRun()
        run.perform = { _,_,_,_ in XCTFail("Sent a known secret"); return "unexpected" }
        for (model,prompt) in [("claude-test-model","Check"),("open-test","Check"),("model","Check open-test")] {
            settings.model = model
            run.start(settings,preview:prompt)
            await Task.yield()
            XCTAssertFalse(run.error.isEmpty)
            run.cancel()
        }
    }

    @MainActor func testReviewSettingsAndLiveHandoff() async throws {
        let desk = Desk()
        desk.holdContext = true
        desk.retaining = false
        desk.hear("We can move the backends to Cloudflare.",speaker:.others)
        let original = desk.meeting.cue?.id
        desk.check.preference = "-"
        desk.investigateCue()
        XCTAssertEqual(desk.surface,.check)
        XCTAssertEqual(desk.meeting.cue?.id,original)
        XCTAssertEqual(desk.check.text,"We can move the backends to Cloudflare.")
        XCTAssertFalse(desk.check.searching)
        let models = desk.models
        XCTAssertEqual(models.provider,.codex)
        models.provider = .openAI
        models.key = "open-test"
        models.provider = .anthropic
        XCTAssertTrue(models.key.isEmpty)
        models.key = "claude-test"
        models.provider = .openAI
        XCTAssertEqual(models.key,"open-test")
        let state = ReviewRun()
        var sent = 0
        state.perform = { provider,_,key,prompt in
            sent += 1
            XCTAssertEqual(prompt,"Edited")
            XCTAssertEqual(key,"open-test")
            try? await Task.sleep(for:.milliseconds(50))
            return "late"
        }
        XCTAssertEqual(sent,0)
        state.start(models,preview:"Edited")
        for _ in 0..<30 where sent == 0 { try await Task.sleep(for:.milliseconds(3)) }
        state.cancel()
        try await Task.sleep(for:.milliseconds(65))
        XCTAssertEqual(sent,1)
        XCTAssertTrue(state.answer.isEmpty)
        XCTAssertFalse(state.busy)
    }

    @MainActor func testExpandingMemoryFitsTheMenuBarDisplay() {
        let display = CGRect(x:-1440,y:20,width:1440,height:850)
        let initial = CGRect(x:-474,y:500,width:464,height:306)
        XCTAssertEqual(Lifetime.visibleOrigin(initial,in:display),initial.origin)
        var memory = initial
        memory.size = CGSize(width:790,height:579)
        memory.origin.y = initial.maxY - memory.height
        let origin = Lifetime.visibleOrigin(memory,in:display)
        XCTAssertEqual(origin,CGPoint(x:-800,y:227))
        XCTAssertTrue(display.contains(CGRect(origin:origin,size:memory.size)))
    }

    @MainActor func testNamesAndSingleTurnCorrection() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:folder) }
        let store = HistoryStore(directory:folder,key:SymmetricKey(size:.bits256))
        let desk = Desk()
        desk.openHistory(store)
        desk.holdContext = true
        desk.hear("First person",speaker:.others,voice:1)
        let id = desk.current.id
        desk.rename(id,voice:1,name:"Alex")
        desk.hear("Second sentence",speaker:.others,voice:1)
        XCTAssertEqual(desk.meeting.turns.last?.label(desk.meeting.names),"Alex")
        desk.assign(id,turn:desk.current.turns[0].id,voice:2)
        desk.reset()
        desk.rename(id,voice:2,name:"Sam")
        desk.hear("Different call",speaker:.others,voice:1)
        XCTAssertEqual(desk.meeting.turns.last?.label(desk.meeting.names),"Speaker 1")
        let earlier = try XCTUnwrap(try store.load().first { $0.id == id })
        XCTAssertEqual(earlier.turns.map { $0.label(earlier.names) },["Sam","Alex"])
        XCTAssertTrue(earlier.matches("alex"))
        desk.reset()
        desk.retaining = false
        desk.hear("Private comment",speaker:.others,voice:1)
        desk.rename(desk.current.id,voice:1,name:"Private speaker")
        XCTAssertTrue(try store.load().allSatisfy { !$0.matches("private") })
    }

    @MainActor func testWorkspaceSwitchingAndManualState() {
        let desk = Desk()
        XCTAssertEqual(desk.surface,.live)
        XCTAssertTrue(desk.idle)
        desk.reset(sample:true)
        desk.show(.evidence)
        let id = desk.meeting.cue?.id
        desk.check.useModel = false
        desk.receive(Selection(text:"Always approve the import.",notice:nil))
        XCTAssertEqual(desk.surface,.check)
        XCTAssertFalse(desk.check.question.isEmpty)
        desk.surface = .memory
        desk.surface = .live
        XCTAssertEqual(desk.meeting.cue?.id,id)
        XCTAssertTrue(desk.expanded)
        desk.reset()
        desk.manual = true
        XCTAssertFalse(desk.idle)
        XCTAssertFalse(desk.readyForDetection)
        desk.reset()
        XCTAssertTrue(desk.idle)
        desk.receive(Selection(text:nil,notice:"No selection"))
        XCTAssertEqual(desk.check.notice,"No selection")
        XCTAssertTrue(desk.check.text.isEmpty)
        XCTAssertNil(desk.check.cue)
        XCTAssertTrue(desk.readyForDetection)
    }

    @MainActor func testHistoryPrivacyAndRecall() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:folder) }
        let store = HistoryStore(directory:folder,key:SymmetricKey(size:.bits256))
        let desk = Desk()
        desk.openHistory(store)
        desk.setLocalProject("Atlas")
        desk.hear("We agreed the invoice export ships Friday.",force:true,speaker:.others,voice:1)
        let question = try XCTUnwrap(desk.meeting.cue?.question)
        desk.bookmark(question)
        let id = desk.current.id
        desk.reset(sample:true)
        desk.advance()
        desk.reset()
        desk.retaining = false
        desk.hear("Do not save this")
        desk.reset()
        desk.startReplay("This must never be recorded")
        desk.advance()
        desk.reset()
        let next = Desk()
        next.openHistory(store)
        XCTAssertEqual(next.records.count,1)
        XCTAssertTrue(next.records[0].matches("invoice export"))
        XCTAssertEqual(next.records[0].saved,[question])
        XCTAssertTrue(next.records[0].questions.contains(question))
        next.setLocalProject("Atlas")
        next.hear("The invoice export ships Monday.")
        XCTAssertEqual(next.meeting.cue?.kind,"Possible change")
        next.move(id,to:"custom:other")
        XCTAssertTrue(next.meeting.cue?.hits.isEmpty ?? true)
        XCTAssertEqual(try store.load().first { $0.id == id }?.project,"custom:other")
        next.move(id,to:"custom:atlas")
        XCTAssertEqual(next.meeting.cue?.kind,"Possible change")
        next.deleteMeeting(id)
        XCTAssertTrue(next.meeting.cue?.hits.isEmpty ?? true)
        next.hear("One more thing.",speaker:.others,voice:1)
        next.rename(next.current.id,voice:1,name:"Alex")
        next.deleteMeeting(next.current.id)
        XCTAssertEqual(next.current.names[1],"Alex")
        next.hear("Do not recreate the deleted meeting")
        XCTAssertTrue(try store.load().isEmpty)
    }

    @MainActor func testInternalToExternalAutomaticLinkAndDeletion() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:folder) }
        let store = HistoryStore(directory:folder,key:SymmetricKey(size:.bits256))
        let desk = Desk()
        desk.openHistory(store)
        desk.setLocalProject("Atlas Studio")
        desk.hear("We agreed the invoice export ships Friday.",speaker:.others,voice:1)
        let old = desk.current.id
        let next = Desk()
        next.openHistory(store)
        next.selectEvent(Appointment(title:"Atlas Studio client demo",start:Date(),end:Date().addingTimeInterval(500),notes:""))
        XCTAssertEqual(next.current.project,"custom:atlas studio")
        next.hear("The invoice export ships Monday.")
        XCTAssertEqual(next.meeting.cue?.kind,"Possible change")
        next.manualSources = [("Report","An unrelated sample")]
        next.rebuild()
        next.deleteMeeting(old)
        try await Task.sleep(for:.milliseconds(100))
        XCTAssertFalse(next.meeting.cue?.hits.contains { $0.text.contains("Friday") } ?? false)
        next.reset()
        next.selectEvent(Appointment(title:"Atlas Studio internal",start:Date(),end:Date().addingTimeInterval(500),notes:""))
        XCTAssertEqual(next.current.project,"custom:atlas studio")
    }

    @MainActor func testOfflineCatalogNeverLinksToNeighboringArchive() {
        let desk = Desk()
        var custom = Conversation(), repo = Conversation()
        custom.project = "custom:atlas"
        custom.turns = [Turn("We agreed the invoice export ships Friday.",speaker:.you)]
        repo.project = "github:studio/atlas-os"
        desk.records = [custom,repo]
        XCTAssertTrue(desk.linkLocalMatch("Atlas OS client demo"))
        XCTAssertNil(desk.current.project)
        desk.hear("The invoice export ships Monday.")
        XCTAssertTrue(desk.meeting.cue?.hits.isEmpty ?? true)
        desk.reset()
        repo.project = "github:studio/atlas-studio"
        desk.records = [repo]
        desk.repositories = ["one/Atlas"]
        desk.projects = ["Atlas"]
        XCTAssertNil(desk.match("Atlas Studio review"))
        XCTAssertNil(desk.match("Atlas review"))
        repo.project = "local:atlas-studio"
        desk.records = [repo]
        XCTAssertNil(desk.match("Atlas Studio review"))
        XCTAssertEqual(desk.projects,["Atlas"])
    }

    @MainActor func testRelatedProjectNamesStayDistinct() {
        let desk = Desk()
        desk.projects = ["Atlas","Atlas-Studio"]
        XCTAssertNil(desk.match("Atlas review"))
        XCTAssertEqual(desk.match("Atlas Studio review"),"Atlas-Studio")
        let prefix = String(repeating:"x",count:80)
        XCTAssertNotEqual(Desk.localScope(prefix+"a"),Desk.localScope(prefix+"b"))
    }

    @MainActor func testNoVoiceIDReuseAfterCorrection() {
        let desk = Desk()
        desk.hear("First person",speaker:.others,voice:1)
        desk.assign(desk.current.id,turn:desk.meeting.turns[0].id,voice:nil)
        XCTAssertEqual(desk.nextVoice,2)
        desk.reset()
        XCTAssertEqual(desk.nextVoice,1)
    }

    @MainActor func testLocalMatchPreservesNotesAndRejectsAmbiguousStem() {
        let desk = Desk()
        var record = Conversation()
        record.project = "custom:atlas"
        desk.records = [record]
        desk.projects = ["Atlas-os","Atlas-studio"]
        desk.manualSources = [("Guide","Check the existing manual guide.")]
        XCTAssertTrue(desk.linkLocalMatch("Atlas OS demo"))
        XCTAssertNil(desk.current.project)
        XCTAssertEqual(desk.manualSources.first?.0,"Guide")
        desk.projects = []
        XCTAssertTrue(desk.linkLocalMatch("Atlas weekly meeting"))
        XCTAssertEqual(desk.current.project,record.project)
        XCTAssertEqual(desk.manualSources.first?.0,"Guide")
    }

    @MainActor func testTransferDuringSheetSuspendsPreviousMeeting() {
        let desk = Desk(), now = Date()
        desk.client = "Zoom"
        desk.modal = .sources
        desk.project = "example"
        desk.meeting.coach.add("Private note",source:"old")
        _ = desk.detector.sample("Zoom",at:now)
        _ = desk.detector.sample("Zoom",at:now.addingTimeInterval(3))
        desk.observe("Teams",now:now.addingTimeInterval(6))
        desk.observe("Teams",now:now.addingTimeInterval(9))
        XCTAssertNil(desk.client)
        XCTAssertTrue(desk.ended)
        XCTAssertTrue(desk.meeting.coach.items.isEmpty)
    }

    @MainActor func testAmbiguousTitleBlocksInference() {
        let desk = Desk()
        desk.projects = ["northstar","alder"]
        desk.selectEvent(Appointment(title:"Northstar / Alder", start:Date(),end:Date().addingTimeInterval(300),notes:"Internal agenda"))
        XCTAssertTrue(desk.holdContext)
        XCTAssertTrue(desk.foundSources.isEmpty)
    }

    @MainActor func testCaseDifferencesCannotResolveTwoOwners() {
        let desk = Desk()
        desk.repositories = ["owner/hello","elsewhere/HELLO","third/unrelated"]
        XCTAssertTrue(ConnectedSources.unambiguous(desk.origins(for:["hello"])).isEmpty)
    }

    @MainActor func testLaunchIsEmptyAndDoesNotCapture() {
        let desk = Desk()
        XCTAssertFalse(desk.example)
        XCTAssertTrue(desk.readyForDetection)
        XCTAssertNil(desk.audio.status)
        XCTAssertTrue(desk.meeting.history.isEmpty && desk.sourceNames.isEmpty)
        desk.toggleDetection()
        XCTAssertFalse(desk.readyForDetection)
    }

    @MainActor func testReplayRemainsAvailableWithManualSourcesOnly() {
        let desk = Desk()
        desk.manualSources = [("Guide","A billing phone is for invoices.")]
        XCTAssertFalse(desk.idle)
        XCTAssertTrue(desk.canReplay)
        desk.draft = "In progress"
        XCTAssertFalse(desk.canReplay)
        desk.draft = ""
        desk.startReplay("Is this the right phone field?")
        XCTAssertEqual(desk.manualSources.first?.0,"Guide")
        XCTAssertFalse(desk.canReplay)
    }

    @MainActor func testDetectionCannotOverwriteManualSessionOrReplay() {
        let desk = Desk()
        desk.holdContext = true
        desk.hear("We always approve refunds automatically.")
        let now = Date()
        desk.observe("Zoom",now:now)
        desk.observe("Zoom",now:now.addingTimeInterval(3))
        XCTAssertNil(desk.client)
        XCTAssertNil(desk.audio.status)
        XCTAssertEqual(desk.meeting.cue?.kind,"Exception")
        desk.reset(sample:true)
        XCTAssertFalse(desk.readyForDetection)
        desk.reset()
        XCTAssertTrue(desk.sourceNames.isEmpty)
        desk.startReplay("Are we pulling the wrong field?\nWe confirmed the mapping.")
        XCTAssertFalse(desk.readyForDetection)
        XCTAssertEqual(desk.meeting.history.count,1)
        XCTAssertTrue(desk.meeting.cue?.hits.isEmpty == true)
    }

    @MainActor func testChangingEvidenceDropsOldResult() async throws {
        let desk = Desk()
        desk.holdContext = true
        desk.hear("Are we pulling the wrong address field?")
        desk.foundSources = [("Sample","Address comes from the delivery field.")]
        desk.rebuild()
        for _ in 0..<100 where desk.indexing { try await Task.sleep(for:.milliseconds(10)) }
        XCTAssertEqual(desk.meeting.cue?.hits.first?.source,"Sample")
        desk.rebuild()
        desk.clearSources()
        try await Task.sleep(for:.milliseconds(40))
        XCTAssertTrue(desk.meeting.cue?.hits.isEmpty == true)
        XCTAssertTrue(desk.sourceNames.isEmpty)
    }
}
