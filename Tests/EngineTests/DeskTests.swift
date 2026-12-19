import XCTest
import CryptoKit
import Engine
@testable import Counterexample

final class DeskTests: XCTestCase {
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
