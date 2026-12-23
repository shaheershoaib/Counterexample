import AppKit
import SwiftUI
import XCTest
@testable import Counterexample
@testable import Engine

@MainActor
final class SpokenMeetingTests: XCTestCase {
    private enum Want { case line, quiet, either }

    // Every meeting is fictional. "line" marks a turn that earlier turns contradict or that leaves the next step undecided.
    private let meetings: [(String,[(Speaker,String,Want)])] = [
        ("launch",[
            (.others,"Morning everyone, can you all hear me okay?",.quiet),
            (.others,"Most of our customers were closed last week for the holiday.",.quiet),
            (.others,"Support tickets dropped by half last week, so the new help page is clearly working.",.line),
            (.you,"Great, thanks for pulling those numbers.",.quiet),
            (.others,"We checked the booking page on two laptops, so phones will be fine for Friday.",.line),
            (.others,"I will send the calendar invite after this call.",.quiet)
        ]),
        ("fair",[
            (.others,"The caterer needs our final headcount ten days before the fair.",.quiet),
            (.others,"Let's keep signups open until the night before so more people can join.",.line),
            (.you,"Sounds good to me, I like that.",.either),
            (.others,"We agreed to pay extra for the bigger tent and everyone is fine with that cost.",.quiet),
            (.others,"Someone should probably talk to the city about parking at some point.",.line)
        ]),
        ("vendor",[
            (.others,"The cheaper plan covers five people.",.quiet),
            (.others,"There are eight of us who sign in every day.",.either),
            (.others,"So let's go with the cheaper plan and save the money.",.line),
            (.others,"Could you send me the notes when we are done?",.quiet),
            (.others,"Moving the old records over should be easy, they are all in a spreadsheet.",.line)
        ])
    ]
    private let unrelated = [
        ("Git · birch-studio @ abc1234","Dana changed the spacing on the profile screen."),
        ("API · birch-studio @ abc1234","The profile screen reads the account route."),
        ("Workflow · birch-web @ def5678","Release workflow runs tests.")
    ]

    private func claude(_ prompt: String, model: String) async throws -> String {
        try await withCheckedThrowingContinuation { reply in
            DispatchQueue.global().async {
                let process = Process(), input = Pipe(), output = Pipe()
                process.executableURL = URL(fileURLWithPath:"/usr/bin/env")
                process.arguments = ["claude","-p","--safe-mode","--tools","","--no-session-persistence","--model",model,
                                     "--system-prompt","Follow the user's instructions exactly."]
                process.currentDirectoryURL = FileManager.default.temporaryDirectory
                process.environment = ProcessInfo.processInfo.environment.merging(["MAX_THINKING_TOKENS":"0"]) { $1 }
                process.standardInput = input
                process.standardOutput = output
                process.standardError = FileHandle.nullDevice
                do {
                    try process.run()
                    input.fileHandleForWriting.write(Data(prompt.utf8))
                    try input.fileHandleForWriting.close()
                    let data = output.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    guard process.terminationStatus == 0 else { throw ModelReview.Failure.connection }
                    reply.resume(returning:String(decoding:data,as:UTF8.self))
                } catch { reply.resume(throwing:error) }
            }
        }
    }

    private func spoken() -> Desk {
        let desk = Desk()
        desk.retaining = false
        desk.models.liveEnabled = true
        return desk
    }

    private func settle(_ desk: Desk, reviews: Int, _ prompts: () -> Int) async throws {
        for _ in 0..<300 where desk.models.live.busy || prompts() < reviews { try await Task.sleep(for:.milliseconds(10)) }
        XCTAssertFalse(desk.models.live.busy)
        XCTAssertEqual(prompts(),reviews)
    }

    func testSpeechDuringAReviewKeepsItsAnswerThenReviewsTheLatestClaim() async throws {
        for interruption in ["Okay.","The caterer also needs a final menu by then.","We don't have a printer for the signs so someone should borrow one."] {
            let desk = spoken(), run = desk.models.live
            var prompts = [String](), held: CheckedContinuation<String,Never>?
            run.perform = { _,_,_,prompt in
                prompts.append(prompt)
                if prompts.count == 1 { return await withCheckedContinuation { held = $0 } }
                return "PASS"
            }
            desk.hear("Signups can stay open until the night before the fair.",speaker:.others)
            for _ in 0..<100 where held == nil { try await Task.sleep(for:.milliseconds(10)) }
            desk.hear("Great, that gives people plenty of time.",speaker:.you)
            desk.hear(interruption,speaker:.others)
            XCTAssertTrue(run.busy)
            held?.resume(returning:"SAY: The caterer needs the headcount ten days earlier.\nREASON: The count closes first [Latest turn].")
            try await settle(desk,reviews:2) { prompts.count }
            XCTAssertEqual(desk.suggestions.map(\.advice.line),["The caterer needs the headcount ten days earlier."])
            XCTAssertEqual(desk.suggestion?.advice.line,"The caterer needs the headcount ten days earlier.")
            // Speech that arrived together shares one request for the newest claim.
            XCTAssertTrue(try XCTUnwrap(prompts.dropFirst().first).contains(interruption == "Okay." ? "plenty of time" : interruption))
        }
    }

    func testCorrectionsAndTopicChangesStillDiscardAReviewInFlight() async throws {
        for change in ["Not anymore.","Actually, we close signups two weeks before.","Moving on, the parking permit is approved."] {
            let desk = spoken(), run = desk.models.live
            var held: CheckedContinuation<String,Never>?, sent = 0
            run.perform = { _,_,_,_ in
                sent += 1
                if sent == 1 { return await withCheckedContinuation { held = $0 } }
                return "PASS"
            }
            desk.hear("Signups can stay open until the night before the fair.",speaker:.others)
            for _ in 0..<100 where held == nil { try await Task.sleep(for:.milliseconds(10)) }
            desk.hear(change,speaker:.others)
            held?.resume(returning:"SAY: The caterer needs the headcount ten days earlier.\nREASON: The count closes first [Latest turn].")
            for _ in 0..<60 { try await Task.sleep(for:.milliseconds(5)) }
            XCTAssertFalse(run.busy)
            XCTAssertTrue(desk.suggestions.isEmpty,change)
        }
    }

    func testEarlierSuggestionsStayListedNewestFirst() async throws {
        let desk = spoken(), run = desk.models.live
        let replies = ["SAY: Phones were never part of that check.\nREASON: Only laptops were tried [Latest turn].",
                       "PASS",
                       "ASK: Who is calling the city about parking?\nREASON: Nobody owns the call yet [Latest turn].",
                       "SAY: Phones were never part of that check.\nREASON: Only laptops were tried [Earlier turns].",
                       "SAY: Five seats cannot cover eight daily users.\nREASON: Eight people sign in [Earlier turns]."]
        var sent = 0
        run.perform = { _,_,_,_ in defer { sent += 1 }; return replies[sent] }
        let turns = ["We checked the booking page on two laptops.","The weather looks good for Friday.",
                     "Someone should talk to the city about parking.","The booking page is ready to go.",
                     "Let us take the cheaper plan with five seats."]
        for (i,text) in turns.enumerated() {
            desk.hear(text,speaker:.others)
            try await settle(desk,reviews:i + 1) { sent }
            if i == 1 { XCTAssertEqual(desk.suggestion?.advice.line,"Phones were never part of that check.") }
        }
        XCTAssertEqual(desk.suggestions.map(\.advice.line),["Five seats cannot cover eight daily users.",
                                                            "Who is calling the city about parking?",
                                                            "Phones were never part of that check."])
        XCTAssertEqual(desk.suggestions.map(\.turn.text),[turns[4],turns[2],turns[0]])
        // Marking an older line leaves it in the list with its new state.
        desk.asked(try XCTUnwrap(desk.suggestions.last))
        XCTAssertEqual(desk.suggestions.count,3)
        XCTAssertEqual(desk.suggestions.last?.advice.raised,true)
        XCTAssertEqual(desk.meeting.exchange?.claim,turns[0])
        desk.models.liveEnabled = false
        XCTAssertTrue(desk.suggestions.isEmpty)
    }

    func testNewSpeechStopsWaitingForAStuckReview() async throws {
        let desk = spoken(), run = desk.models.live
        desk.patience = 0
        var prompts = [String](), held: CheckedContinuation<String,Never>?
        run.perform = { _,_,_,prompt in
            prompts.append(prompt)
            if prompts.count == 1 { return await withCheckedContinuation { held = $0 } }
            return "ASK: Who is calling the city about parking?\nREASON: Nobody owns the call yet [Latest turn]."
        }
        desk.hear("Signups can stay open until the night before the fair.",speaker:.others)
        for _ in 0..<100 where held == nil { try await Task.sleep(for:.milliseconds(10)) }
        desk.hear("Someone should talk to the city about parking.",speaker:.others)
        try await settle(desk,reviews:2) { prompts.count }
        held?.resume(returning:"SAY: The caterer needs the headcount ten days earlier.\nREASON: The count closes first [Latest turn].")
        for _ in 0..<20 { try await Task.sleep(for:.milliseconds(5)) }
        XCTAssertEqual(desk.suggestions.map(\.advice.line),["Who is calling the city about parking?"])
    }

    func testAnEarlierPointQuotesTheWholeSplitStatement() async throws {
        let desk = spoken(), run = desk.models.live
        run.perform = { _,_,_,prompt in
            prompt.contains("phones will be fine") ? "SAY: Phones were never part of that check.\nREASON: Only laptops were tried [Latest turn]." : "PASS"
        }
        for piece in ["We checked the booking page","on two laptops","so phones will be fine"] { desk.hear(piece,speaker:.others) }
        for _ in 0..<300 where run.busy || desk.suggestions.isEmpty { try await Task.sleep(for:.milliseconds(10)) }
        let point = try XCTUnwrap(desk.suggestions.first)
        XCTAssertEqual(point.claim,"We checked the booking page on two laptops so phones will be fine")
    }

    func testDrawingThePanelNeverAsksForTheLoginItem() async throws {
        _ = NSApplication.shared
        final class Reads: @unchecked Sendable { var main = 0, other = 0; let lock = NSLock() }
        let desk = spoken(), reads = Reads()
        desk.loginStatus = {
            reads.lock.withLock { if Thread.isMainThread { reads.main += 1 } else { reads.other += 1 } }
            return true
        }
        let host = NSHostingView(rootView:Workspace(desk:desk))
        for i in 0..<5 {
            desk.note = "Update \(i)"
            host.layoutSubtreeIfNeeded()
            _ = host.fittingSize
        }
        XCTAssertEqual(reads.main + reads.other,0)
        desk.refreshLogin()
        for _ in 0..<100 where !desk.opensAtLogin { try await Task.sleep(for:.milliseconds(10)) }
        XCTAssertTrue(desk.opensAtLogin)
        XCTAssertEqual([reads.main,reads.other],[0,1])
    }

    func testAnEarlierLineStaysUpWithoutBringingThePanelForward() async throws {
        let desk = spoken(), run = desk.models.live
        var sent = 0
        run.perform = { _,_,_,_ in
            sent += 1
            return sent == 1 ? "ASK: Who is calling the city about parking?\nREASON: Nobody owns the call yet [Latest turn]." : "PASS"
        }
        desk.hear("Someone should talk to the city about parking.",speaker:.others)
        try await settle(desk,reviews:1) { sent }
        XCTAssertTrue(desk.hasLiveSuggestion)
        desk.hear("The weather looks good for Friday.",speaker:.others)
        try await settle(desk,reviews:2) { sent }
        XCTAssertEqual(desk.suggestion?.advice.line,"Who is calling the city about parking?")
        XCTAssertFalse(desk.hasLiveSuggestion)
        desk.dismiss(try XCTUnwrap(desk.suggestion))
        XCTAssertNil(desk.suggestion)
        XCTAssertEqual(desk.suggestions.count,1)
    }

    func testSpeechFragmentsAreReviewedAsOneStatement() {
        var meeting = Meeting()
        meeting.hear("Most customers were closed last week.",speaker:.others,advising:true)
        meeting.hear("Tickets dropped by half",speaker:.others,advising:true)
        meeting.hear("so the help page",speaker:.others,advising:true)
        meeting.hear("works",speaker:.others,advising:true)
        XCTAssertEqual(meeting.cue?.trigger,"Tickets dropped by half so the help page works")
        XCTAssertEqual(meeting.liveContext,["Others: Most customers were closed last week."])
        // Another voice, typing and a new topic each start their own statement.
        meeting.hear("we should copy it everywhere",speaker:.you,advising:true)
        XCTAssertEqual(meeting.cue?.trigger,"we should copy it everywhere")
        meeting.dismiss()
        meeting.hear("and then ship it on Friday",speaker:.you,advising:true)
        XCTAssertEqual(meeting.cue?.trigger,"and then ship it on Friday")
        XCTAssertTrue(meeting.liveContext.isEmpty)
        // Short sentences share an entry, so five entries reach further back than five snippets.
        var long = Meeting()
        for i in 1...12 { long.hear("Point number \(i) is about seats.",speaker:.others,advising:true) }
        XCTAssertTrue(long.liveContext.joined().contains("Point number 1 is"))
        XCTAssertLessThanOrEqual(long.liveContext.count,5)
        XCTAssertTrue(long.liveContext.allSatisfy { $0.count <= 230 })
    }

    func testConversationPointSurvivesUnrelatedGitButUncitedAndVerifiedWorkStayStrict() throws {
        let point = "SAY: Eight people cannot share five seats.\nREASON: Eight people sign in every day "
        let git: Set<String> = ["[R1]","[R2]"]
        let reply = try ModelReview.liveAssessment(point + "[Earlier turns].",citations:[],work:git,provisional:true)
        XCTAssertEqual(reply.line,"Eight people cannot share five seats.")
        XCTAssertEqual(reply.answer,"Eight people sign in every day (From this meeting).")
        XCTAssertThrowsError(try ModelReview.liveAssessment(point + "already.",citations:[],work:git,provisional:true))
        XCTAssertThrowsError(try ModelReview.liveAssessment(point + "[Others].",citations:[],work:git,provisional:true))
        XCTAssertThrowsError(try ModelReview.liveAssessment(point + "[Earlier turns].",citations:[],work:git))
        // An explained PASS is silence. One that cites project evidence or gives no reason is malformed.
        XCTAssertNil(try ModelReview.liveAssessment("PASS\n\nThe point was already settled.",citations:[],work:git).line)
        XCTAssertNil(try ModelReview.liveAssessment("PASS. The holiday [Earlier turns] explains it.",citations:[],work:git).line)
        XCTAssertThrowsError(try ModelReview.liveAssessment("PASS. The screen changed [R1].",citations:[],work:git))
        XCTAssertThrowsError(try ModelReview.liveAssessment("PASS\nSAY: Eight people cannot share five seats.",citations:[],work:[]))
        // Text before one clear line is dropped. The line and its reason face the same checks.
        for lead in ["The plan is too small.\n\n","PASS. That point stays open.\n\n"] {
            let found = try ModelReview.liveAssessment(lead + point + "[Earlier turns].",citations:[],work:git,provisional:true)
            XCTAssertEqual(found.line,"Eight people cannot share five seats.")
            XCTAssertFalse(found.answer.contains("plan") || found.answer.contains("stays open"))
        }
        XCTAssertThrowsError(try ModelReview.liveAssessment("One.\nSAY: Eight people came.\nASK: Who came?\nREASON: Eight [Earlier turns].",citations:[],work:[]))
        let closing = try ModelReview.liveAssessment("SAY: eight people cannot share five seats.\nREASON: Eight sign in [Earlier turns]. Who will buy more?",citations:[],work:[])
        XCTAssertEqual(closing.line,"Eight people cannot share five seats.")
        XCTAssertEqual(closing.answer,"Eight sign in (From this meeting).")
        XCTAssertThrowsError(try ModelReview.liveAssessment("SAY: Eight people cannot share five seats.\nREASON: Who will buy more?",citations:[],work:[]))
        for empty in ["No source here states a seat limit.","No agreement to pay extra appears in the conversation."] {
            XCTAssertNil(try ModelReview.liveAssessment("SAY: \(empty)\nREASON: Nothing covers it [Earlier turns].",citations:[],work:[]).line)
        }
        XCTAssertEqual(try ModelReview.liveAssessment("SAY: Eight people cannot share five seats.\nREASON: [Earlier turns] name eight people.",citations:[],work:[]).answer,
                       "The earlier turns name eight people.")
    }

    // CHECK_SYNTHETIC_CUE=meeting sends only the fictional turns above through the signed-in Claude CLI.
    func testSignedInSpokenMeetingsWhenRequested() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["CHECK_SYNTHETIC_CUE"] == "meeting", env["CI"] == nil else { return }
        var tally: [String:[String:Int]] = [:]
        try await withThrowingTaskGroup(of:[(String,Want,String,String)].self) { group in
            for (name,turns) in meetings {
                for (evidence,split) in [(false,false),(true,false),(false,true)] {
                    group.addTask { @MainActor in
                        let desk = Desk(), run = desk.models.live
                        desk.retaining = false
                        desk.manual = true
                        desk.workRoot = URL(fileURLWithPath:"/fictional")
                        desk.repositories = ["example/birch-studio","example/birch-web"]
                        desk.updateCatalog([])
                        desk.inspectWork = { [unrelated = self.unrelated] _,_,_,_ in evidence ? unrelated : [] }
                        let review = ModelReview { request in
                            let body = try JSONSerialization.jsonObject(with:request.httpBody ?? Data()) as? [String:Any]
                            let prompt = (body?["messages"] as? [[String:String]])?.first?["content"] ?? ""
                            let text = try await self.claude(prompt,model:body?["model"] as? String ?? "")
                            return (200,try JSONSerialization.data(withJSONObject:["stop_reason":"end_turn","content":[["type":"text","text":text]]]))
                        }
                        var raw = ""
                        run.perform = { _,_,_,prompt in
                            raw = try await review.review(provider:.anthropic,model:"claude-sonnet-4-6",apiKey:"synthetic",preview:prompt,live:true)
                            return raw
                        }
                        desk.models.liveEnabled = true
                        var rows: [(String,Want,String,String)] = []
                        for (speaker,text,want) in turns {
                            raw = ""
                            let before = Set(desk.suggestions.map(\.id))
                            let words = text.split(separator:" ")
                            let pieces = split ? stride(from:0,to:words.count,by:5).map { words[$0..<min($0 + 5,words.count)].joined(separator:" ") } : [text]
                            for piece in pieces { desk.hear(piece,speaker:speaker) }
                            for _ in 0..<800 where run.busy { try await Task.sleep(for:.milliseconds(50)) }
                            // Fragments can finish several reviews. Count any new line, not only the last review.
                            for _ in 0..<800 where run.busy { try await Task.sleep(for:.milliseconds(50)) }
                            let new = desk.suggestions.filter { !before.contains($0.id) }.compactMap(\.advice.line)
                            let result = !new.isEmpty ? "line" : !run.error.isEmpty ? "rejected" : run.quiet ? "quiet" : "none"
                            rows.append((name + (evidence ? "+git" : split ? "+fragments" : ""),want,result,text + "\n      -> " + (new.isEmpty ? run.error : new.joined(separator:" || ")) + " | raw: " + raw.replacing("\n",with:" / ")))
                        }
                        return rows
                    }
                }
            }
            for try await rows in group {
                for (meeting,want,result,detail) in rows {
                    print("[\(meeting)] want \(want) got \(result): \(detail)")
                    tally[(meeting.split(separator:"+").dropFirst().first.map(String.init) ?? "whole") + " want \(want)",default:[:]][result,default:0] += 1
                }
            }
        }
        for (key,value) in tally.sorted(by:{ $0.key < $1.key }) { print("TALLY",key,value.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator:" ")) }
    }
}
