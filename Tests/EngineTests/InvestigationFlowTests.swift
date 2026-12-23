import XCTest
import SwiftUI
import CryptoKit
@testable import Counterexample
@testable import Engine

@MainActor
final class InvestigationFlowTests: XCTestCase {
    private let claim = "Morgan made UI updates on the prototype and says frontend changes are quick across all our apps."
    private let facts = [
        ("Git · birch-studio @ abc1234","Morgan edited the schedule overlay."),
        ("API · birch-studio @ abc1234","The schedule data comes from a fake route."),
        ("Workflow · birch-web @ def5678","Release workflow runs tests.")
    ]
    private let answer = "The schedule screen reads a fake route [R2]. A real booking may need server changes.\nWhich booking actions already work for a signed-in user?"

    private func desk() -> Desk {
        let desk = Desk()
        desk.retaining = false
        desk.workRoot = URL(fileURLWithPath:"/fictional")
        desk.repositories = ["example/birch-studio","example/birch-web"]
        desk.updateCatalog([])
        desk.inspectWork = { [facts] _,_,_,_ in facts }
        return desk
    }

    private func settle(_ run: ReviewRun) async throws {
        for _ in 0..<200 where run.busy { try await Task.sleep(for:.milliseconds(10)) }
        XCTAssertFalse(run.busy)
    }

    private let paired = "SAY: A single order status can hide a partial delivery.\nThe order has only one status [R2].\nWHY: If the first box marks the order delivered, the second box could stop showing as outstanding."

    private let screen = WorkEvidence.ScreenChange(screen:"Seat availability",trail:["Bookings","Seat availability"],
        observed:"The screen reuses the seat list while the data stays the same.",context:"It already received a count of available seats.",
        reference:"birch-web @ abcdef12 · bookings/availability.tsx · line 42")

    func testNamedScreenFactIsReadableBeforeEitherReviewAndClearsOnWithdrawal() async throws {
        let desk = Desk(), run = desk.models.live
        desk.models.liveEnabled = true
        var held: CheckedContinuation<String,Never>?
        run.perform = { _,_,_,_ in await withCheckedContinuation { held = $0 } }
        run.advise(desk.models,preview:"Changes are always easy.",material:ReviewMaterial(work:{
            let title = "Git birch-web @ abcdef12"
            var sample = WorkEvidence.Snapshot([(title,"Modified seats."),("API birch-web @ abcdef12","Header notes")])
            sample.changes[title] = self.screen
            return sample
        },turnID:UUID()))
        for _ in 0..<90 where held == nil { try await Task.sleep(for:.milliseconds(8)) }
        XCTAssertTrue(run.earlyEvidence?.contains(screen.screen) == true)
        XCTAssertTrue(run.earlyEvidence?.contains(screen.observed) == true)
        XCTAssertNil(run.spokenLine)
        desk.models.liveEnabled = false
        held?.resume(returning:"PASS")
        try await settle(run)
        XCTAssertNil(run.earlyEvidence)
        XCTAssertNil(run.change)
    }

    func testDirectScreenContractReachesTheFirstReviewWithoutASecondRequest() async throws {
        for provider in [ModelReview.Provider.codex,.apple] {
            for kind in ["a new endpoint","a change to the existing endpoint","no contract change"] {
                let desk = Desk(), run = desk.models.live
                desk.models.provider = provider
                desk.models.liveEnabled = true
                let source = "Git birch-web @ abcdef12"
                let trace = "Screen data birch-web @ abcdef12"
                let detail = "Existing screen query links to GET demo/app/api/venues/report/route.ts. The backend spec calls for " + kind + "."
                let turn = UUID()
                var prompts = [String]()
                let line = "The prototype supplied the counts, but the plan for the real app calls for \(kind)."
                run.perform = { _,_,_,prompt in
                    prompts.append(prompt)
                    return kind == "no contract change" ? "PASS" : "SAY: \(line)\nSeat availability showed how many seats remained [R2]."
                }
                let request = ModelReview.preview(claim:"That demo proves all upgrades are quick.",evidence:[],live:true,structured:provider == .apple)
                run.advise(desk.models,preview:request,material:ReviewMaterial(reuseAllowed:{ true },work:{
                    var match = WorkEvidence.Snapshot([(source,"Screen title: Seat availability.")],investigate:{ [(trace,detail)] })
                    match.changes[source] = self.screen
                    return match
                },turnID:turn))
                try await settle(run)
                XCTAssertEqual(prompts.count,1)
                XCTAssertTrue(prompts.first?.contains("[R2] \(trace) · \(detail)") == true)
                XCTAssertTrue(run.sources.last?.contains("Screen: Seat availability. It already received a count of available seats.") == true)
                XCTAssertTrue(prompts.first?.contains("Cite [R2] for the screen and any documented plan") == true)
                XCTAssertTrue(prompts.first?.contains("prefer an unresolved decision") == true)
                XCTAssertTrue(prompts.first?.contains("different fact from the opening") == true)
                let prompt = try XCTUnwrap(prompts.first)
                XCTAssertFalse(prompt.contains("Save names and details"))
                let sourceEnd = try XCTUnwrap(prompt.range(of:detail)?.upperBound)
                XCTAssertTrue(prompt[sourceEnd...].contains("The opening must name both"))
                XCTAssertTrue(prompt[sourceEnd...].contains("a complete sentence to the speaker"))
                XCTAssertTrue(prompt[sourceEnd...].contains("what we'd have to do"))
                XCTAssertFalse(prompt[sourceEnd...].contains("exact control name"))
                XCTAssertTrue(prompts.first?.contains("End of evidence.") == true)
                XCTAssertTrue(prompts.first?.contains("endpoint work and signed-in permissions") == true)
                XCTAssertTrue(prompts.first?.contains("PASS if the stated work is already covered") == true)
                XCTAssertFalse(prompts.first?.contains("start with what the earlier version already supplied") == true)
                XCTAssertFalse(prompts.first?.contains("for real") == true)
                XCTAssertEqual(run.sources.count,2)
                if kind == "no contract change" {
                    XCTAssertTrue(run.quiet)
                } else {
                    XCTAssertEqual(run.spokenLine,line)
                    XCTAssertTrue(run.advice(for:turn)?.reason.contains("[R2]") == true)
                    XCTAssertEqual(run.change,screen)
                    XCTAssertTrue(run.explain(from:turn,for:UUID()))
                    XCTAssertEqual(run.spokenLine,"Seat availability showed how many seats remained.")
                    XCTAssertEqual(prompts.count,1)
                }
                desk.models.endMeeting()
            }
        }
    }

    func testScreenExamplePairsOnlyTheControlFromThatRevision() async throws {
        for (delayed,conflict) in [(false,false),(true,false),(false,true),(true,true)] {
            let desk = desk(), run = desk.models.live
            desk.models.liveEnabled = true
            let source = "Git birch-web @ abcdef12"
            let turn = UUID()
            var inputs = [String]()
            run.perform = { _,_,_,prompt in
                inputs.append(prompt)
                guard prompt.contains("[R4]") else { return "PASS" }
                if conflict { return "SAY: The old toggle controls access.\nOn Seat availability the old toggle unlocks every venue [R2] [R4]." }
                return "SAY: The demo skips a permissions check.\nOn Seat availability I can use Preview to switch roles [R3]. We haven't settled who sees every venue [R4]."
            }
            run.advise(desk.models,preview:"Everyone can see every venue.",material:ReviewMaterial(work:{
                var snapshot = WorkEvidence.Snapshot([(source,"A seat list."),
                    ("API birch-web @ abcdef13","Old toggle."),
                    ("API birch-web @ abcdef12",conflict ? "UI references client.ts." : "Preview switch simulates roles.")],investigate:{
                    if delayed { try? await Task.sleep(for:.milliseconds(450)) }
                    return [("Screen data birch-web @ abcdef12","Existing screen query links to GET demo/report. Access is undecided.")]
                })
                snapshot.changes[source] = self.screen
                if !conflict { snapshot.controlSource = "API birch-web @ abcdef12" }
                return snapshot
            },turnID:turn))
            try await settle(run)
            XCTAssertEqual(inputs.count,delayed ? 2 : 1)
            let guidance = try XCTUnwrap(inputs.last?.components(separatedBy:"End of evidence.").last)
            XCTAssertEqual(guidance.contains("exact control name from [R3]"),!conflict)
            XCTAssertEqual(guidance.contains("what it lets me do"),!conflict)
            XCTAssertFalse(guidance.contains("[R2]"))
            XCTAssertEqual(run.advice(for:turn)?.spokenExample,
                           conflict ? nil : "On Seat availability I can use Preview to switch roles. We haven't settled who sees every venue.")
            desk.models.endMeeting()
        }
    }

    func testDirectScreenContractCannotOutliveTheSource() async throws {
        let desk = Desk(), run = desk.models.live, turn = UUID()
        desk.models.liveEnabled = true
        let source = "Git birch-web @ abcdef12"
        var current = true
        var held: CheckedContinuation<String,Never>?
        run.perform = { _,_,_,prompt in
            XCTAssertTrue(prompt.contains("[R2] Screen data"))
            return await withCheckedContinuation { held = $0 }
        }
        run.advise(desk.models,preview:"Any upgrade is quick.",material:ReviewMaterial(currentSources:{ current },work:{
            var match = WorkEvidence.Snapshot([(source,"Modified seats.")],investigate:{
                [("Screen data birch-web @ abcdef12","Existing screen query links to GET demo/app/api/venues/report/route.ts. New endpoint planned.")]
            })
            match.changes[source] = self.screen
            return match
        },turnID:turn))
        for _ in 0..<90 where held == nil { try await Task.sleep(for:.milliseconds(8)) }
        XCTAssertNotNil(held)
        current = false
        held?.resume(returning:"SAY: The plan calls for a new way to count seats.\nSeat availability uses demo counts [R2].")
        try await settle(run)
        XCTAssertNil(run.spokenLine)
        XCTAssertNil(run.earlyEvidence)
        XCTAssertNil(run.advice(for:turn)?.line)
    }

    func testMatchingOpenersFromDifferentScreensKeepTheirProofSeparate() async throws {
        let desk = Desk(), run = desk.models.live
        desk.models.liveEnabled = true
        let first = "Git birch-web @ abcdef12", other = "Git birch-web @ abcdef13"
        let line = "SAY: A cached list can miss changes made by another person.\n"
        run.perform = { _,_,_,prompt in
            if prompt.contains("[R3]") {
                try await Task.sleep(for:.milliseconds(80))
                return line + "The calendar refreshes daily [R3]."
            }
            return line + "Seat availability reused the seat list [R1]."
        }
        run.advise(desk.models,preview:"This view is always current.",material:ReviewMaterial(work:{
            var sample = WorkEvidence.Snapshot([(first,"A list"),(other,"A calendar")],investigate:{
                [("Screen data birch-web @ abcdef13","The calendar refreshes daily.")]
            })
            sample.changes[first] = self.screen
            sample.changes[other] = .init(screen:"Calendar",trail:[],observed:"New calendar",context:"",reference:other)
            return sample
        },turnID:UUID()))
        try await settle(run)
        XCTAssertEqual(run.requests.count,2)
        XCTAssertEqual(run.change,screen)
        XCTAssertTrue(run.answer.contains("[R1]"))
        XCTAssertFalse(run.answer.contains("[R3]"))
    }

    func testLateScreenTraceKeepsOneOpeningAndItsStrongerIllustration() async throws {
        let desk = Desk(), run = desk.models.live, turn = UUID()
        desk.models.liveEnabled = true
        let line = "The demo was quick because the organizer had already entered the available seats."
        let reason = "At Seat availability, a restart clears the demo settings [R2]."
        let follow = "Screen data birch-web @ abcdef12"
        let source = "Git birch-web @ abcdef12"
        run.perform = { _,_,_,prompt in
            let late = prompt.contains("[R2]")
            XCTAssertEqual(prompt.contains("Cite [R2] for the screen and any documented plan"),late)
            XCTAssertFalse(prompt.contains("Save names and details"))
            XCTAssertEqual(prompt.components(separatedBy:"Screen: Seat availability.").last?.contains("The opening must name both"),late)
            XCTAssertEqual(prompt.contains("a complete sentence to the speaker"),late)
            XCTAssertFalse(prompt.contains("exact control name"))
            XCTAssertEqual(prompt.contains("End of evidence."),late)
            XCTAssertFalse(prompt.contains("what the prototype already gave us"))
            XCTAssertEqual(prompt.contains("Screen: Seat availability. It already received a count of available seats."),late)
            return "SAY: \(line)\n" + (late ? reason : "The seat list was already available [R1].")
        }
        run.advise(desk.models,preview:"We can ship every change this quickly.",material:ReviewMaterial(work:{
            var snapshot = WorkEvidence.Snapshot([(source,"A seat list.")],investigate:{
                try? await Task.sleep(for:.milliseconds(650))
                return [(follow,"Existing screen query links to GET demo/app/api/venues/report/route.ts. Settings reset on restart.")]
            })
            snapshot.changes[source] = self.screen
            return snapshot
        },turnID:turn))
        try await settle(run)
        XCTAssertEqual(run.spokenLine,line)
        XCTAssertLessThan(try XCTUnwrap(run.firstLineMS),550)
        XCTAssertEqual(run.requests.count,2)
        XCTAssertNil(run.investigation,"Do not show the same line twice")
        XCTAssertEqual(run.advice(for:turn)?.spokenExample,"At Seat availability, a restart clears the demo settings.")
        run.cancel()
        XCTAssertTrue(run.advice(for:turn)?.reason.contains(reason) == true)
    }

    func testDecisionLeadsAndCitedActionCanStayInTheExampleInEitherOrder() async throws {
        for widerFirst in [false,true] {
            let desk = Desk(), run = desk.models.live
            desk.models.liveEnabled = true
            let ask = "Can two people still book the last seat at the same time?"
            let point = "Two people could still get the same seat."
            let phrase = "reusing the existing list of seats"
            var held: CheckedContinuation<String,Never>?
            run.perform = { _,_,_,prompt in
                let wider = prompt.contains("[R2]")
                if wider != widerFirst { return await withCheckedContinuation { held = $0 } }
                let line = wider ? "SAY: \(point)" : "ASK: \(ask)"
                let extra = wider ? " with sample seats [R2]" : ""
                return line + "\nREASON: The Seat availability change covered \(phrase) [R1]\(extra)."
            }
            run.advise(desk.models,preview:"Every booking change is easy.",material:ReviewMaterial(work:{
                var change = self.screen
                change.action = phrase
                let title = "Git birch-web @ abcdef12"
                var sample = WorkEvidence.Snapshot([(title,change.observed)],investigate:{[("Screen data birch-web @ abcdef12","Sample seats")]})
                sample.changes[title] = change
                return sample
            },turnID:UUID()))
            for _ in 0..<100 where held == nil || run.spokenLine == nil { try await Task.sleep(for:.milliseconds(8)) }
            XCTAssertEqual(run.spokenLine,widerFirst ? point : ask)
            held?.resume(returning:"PASS")
            try await settle(run)
            XCTAssertTrue(run.recommendation.contains(phrase))
            XCTAssertEqual(run.change?.screen,screen.screen)
            XCTAssertEqual(run.requests.count,2)
        }
    }

    func testBothReviewOrdersRejectRewritingAQuotedOperation() async throws {
        for badPrimary in [false,true] {
            let desk = Desk(), run = desk.models.live
            desk.models.liveEnabled = true
            let phrase = "reusing the existing list of seats"
            let accepted = "Reusing the existing list of seats could be quick, but two people might still book the same seat."
            let wrong = "Rearranging the prices on the screen takes minutes."
            run.perform = { _,_,_,prompt in
                let second = prompt.contains("[R2]")
                if second == badPrimary { try await Task.sleep(for:.milliseconds(65)) }
                let line = second == badPrimary ? accepted : wrong
                return "SAY: \(line)\nThe same list [R1]" + (second ? " uses sample seats [R2]." : ".")
            }
            run.advise(desk.models,preview:"Every booking change is easy.",material:ReviewMaterial(work:{
                var change = self.screen
                change.action = phrase
                let title = "Git birch-web @ abcdef12"
                var sample = WorkEvidence.Snapshot([(title,change.observed)],investigate:{[("Screen data birch-web @ abcdef12","Sample seats")]})
                sample.changes[title] = change
                return sample
            },turnID:UUID()))
            try await settle(run)
            XCTAssertEqual(run.spokenLine,accepted)
            XCTAssertNil(run.investigation)
            XCTAssertEqual(run.requests.count,2)
        }
    }

    func testSummaryAndExampleUseDifferentLevelsOfDetail() throws {
        let opening = "Changing the demo was quick. Shipping it also involves a planned service and checking signed-in permissions."
        let specific = "On Seat availability, we can switch roles, but who sees group bookings is still undecided."
        var advice = TurnAdvice(line:opening,
            reason:"On Seat availability, we can switch roles [R2], but who sees group bookings is still undecided. [R3]",
            evidence:["[R2] Role switcher","[R3] Open question"],limitation:nil,status:"",change:screen)
        XCTAssertEqual(advice.spokenExample,specific)
        XCTAssertEqual(advice.line,opening)
        XCTAssertTrue(advice.reason.contains("[R3]"))
        XCTAssertEqual(LiveSupport(advice:advice,copy:{ _ in }).title,"Show source · Seat availability")
        advice.prepared = true
        XCTAssertNil(advice.spokenExample)
        advice.prepared = false
        let repeated = TurnAdvice(line:opening,reason:opening + " [R2]",evidence:advice.evidence,
                                  limitation:nil,status:"",change:screen)
        XCTAssertNil(repeated.spokenExample)
        advice.change = nil
        XCTAssertNil(advice.spokenExample)
    }

    func testBothAudioInputsReachTheSameOpeningAndExampleAsTyping() async throws {
        for source in [AudioSource.microphone,.system] {
            let desk = Desk(), run = desk.models.live
            desk.retaining = false
            desk.routeAudio(.both)
            desk.models.liveEnabled = true
            let claim = "All concert tickets can be confirmed online immediately."
            let summary = "Online booking does not guarantee immediate confirmation when some tickets still need approval."
            let illustration = "Student groups need someone to approve their booking."
            desk.manualSources = [("Policy","Concert tickets for student groups require manual approval.")]
            desk.meeting.coach.add("Concert tickets can be booked online.",source:"FAQ")
            run.perform = { _,_,_,prompt in
                XCTAssertTrue(prompt.contains("overall conclusion and why"))
                XCTAssertTrue(prompt.contains("[D1] Policy"))
                return "SAY: \(summary)\n\(illustration) [D1]"
            }
            let receiver = desk.audio.receiver(.both,source:source)
            receiver(claim,false,nil)
            XCTAssertTrue(run.requests.isEmpty)
            receiver(claim,true,nil)
            try await settle(run)
            let turn = try XCTUnwrap(desk.meeting.turns.last)
            XCTAssertEqual(turn.speaker,source == .microphone ? .you : .others)
            let advice = try XCTUnwrap(run.advice(for:turn.id))
            XCTAssertEqual(advice.line,summary)
            XCTAssertEqual(advice.spokenExample,illustration)
            XCTAssertEqual(run.requests.count,1)
            desk.audio.stop()
            receiver("A late fragment",true,nil)
            XCTAssertEqual(desk.meeting.turns.last?.id,turn.id)
            desk.models.endMeeting()
        }
    }

    func testLiveSupportStaysOpenAsEvidenceArrivesAndResetsOnTheNextTurn() async throws {
        _ = NSApplication.shared
        var advice = TurnAdvice(line:"Could two guests pick the same seat?",reason:"The list can go stale.",
                                evidence:[],limitation:nil,status:"")
        var copied = ""
        let support = { LiveSupport(advice:advice,copy:{ copied = $0 }) }
        XCTAssertEqual(support().title,"Why this matters")
        let first = UUID()
        let host = NSHostingView(rootView:support().id(first).frame(width:Workspace.panelWidth - 48))
        let window = NSWindow(contentRect:NSRect(origin:.zero,size:host.fittingSize),styleMask:.borderless,backing:.buffered,defer:false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        func buttons(_ view: NSView) -> [NSButton] {
            view.subviews.compactMap { $0 as? NSButton } + view.subviews.flatMap(buttons)
        }
        let collapsed = host.fittingSize
        XCTAssertLessThan(collapsed.height,30)
        try XCTUnwrap(buttons(host).first).performClick(nil)
        try await Task.sleep(for:.milliseconds(40))
        let reasonOnly = host.fittingSize
        XCTAssertGreaterThan(reasonOnly.height,collapsed.height)
        let example = "One guest could pay for the last seat while another guest still sees it."
        advice.investigation = LiveExample(line:example,reason:"The demo uses sample bookings [R2].",change:screen)
        XCTAssertEqual(support().title,"Show source · Seat availability")
        host.rootView = support().id(first).frame(width:Workspace.panelWidth - 48)
        try await Task.sleep(for:.milliseconds(40))
        window.setContentSize(host.fittingSize)
        host.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(host.fittingSize.height,reasonOnly.height + 80)
        XCTAssertEqual(host.fittingSize.width,collapsed.width)
        let actions = buttons(host)
        XCTAssertEqual(actions.count,2)
        try XCTUnwrap(actions.min { $0.bounds.width < $1.bounds.width }).performClick(nil)
        XCTAssertEqual(copied,"The demo uses sample bookings.")
        host.rootView = support().id(UUID()).frame(width:Workspace.panelWidth - 48)
        try await Task.sleep(for:.milliseconds(40))
        XCTAssertGreaterThan(host.fittingSize.height,collapsed.height)
        XCTAssertLessThan(host.fittingSize.height,reasonOnly.height + 80)
    }

    func testShowChangeFollowsTheCitedTurnAndTheFirstAcceptedSource() async throws {
        for (sourceFirst,pass) in [(false,false),(true,false),(false,true)] {
            let desk = Desk(), run = desk.models.live, turn = UUID()
            desk.retaining = false
            desk.manual = true
            desk.models.liveEnabled = true
            let title = "Git birch-web @ abcdef12"
            var held: CheckedContinuation<String,Never>?
            var calls = 0
            let initial = "SAY: A list of seats might not include new bookings.\nThe list is reused [R1]."
            let later = "SAY: Two guests might still claim the last seat.\nThe list uses sample seats [R7]."
            run.perform = { _,_,_,prompt in
                calls += 1
                let more = prompt.contains("[R7]")
                if more != sourceFirst { return await withCheckedContinuation { held = $0 } }
                return more ? later : pass ? "PASS" : initial
            }
            run.advise(desk.models,preview:"Booking changes are quick.",material:ReviewMaterial(reuseAllowed:{ true },work:{
                var sample = WorkEvidence.Snapshot([(title,"The seat list is reused.")] + (1...5).map { ("Note \($0)","Meeting") },
                    investigate:{ [("Screen data birch-web @ abcdef12","Sample seats")] })
                sample.changes[title] = self.screen
                return sample
            },turnID:turn))
            for _ in 0..<90 where held == nil || (pass ? !run.checkingExample : run.spokenLine == nil) { try await Task.sleep(for:.milliseconds(8)) }
            XCTAssertEqual(run.change,pass ? nil : screen)
            held?.resume(returning:sourceFirst ? initial : later)
            try await settle(run)
            XCTAssertEqual(run.advice(for:turn)?.change,screen)
            XCTAssertEqual(run.investigation?.change,sourceFirst || pass ? nil : screen)
            XCTAssertTrue(run.explain(from:turn,for:UUID()))
            XCTAssertEqual(run.spokenLine,"The list uses sample seats.")
            XCTAssertEqual(run.change,screen)
            run.cancel()
            XCTAssertNil(run.change)
            XCTAssertEqual(run.advice(for:turn)?.change,screen)
            XCTAssertEqual(calls,2)
            desk.models.liveEnabled = false
            XCTAssertNil(run.advice(for:turn))
        }
    }

    func testShowChangeRejectsUncitedFilteredAndUnrelatedSources() async throws {
        for title in ["Screen data birch-web @ badc0ffe","Screen data other-web @ abcdef12","Related birch-web @ abcdef12"] {
            let desk = Desk(), run = desk.models.live, turn = UUID()
            desk.models.liveEnabled = true
            run.perform = { _,_,_,prompt in
                XCTAssertFalse(prompt.contains("filtered"))
                return prompt.contains("[R3]") ? "SAY: A second group could miss their booking.\nAnother source [R3]." :
                    "SAY: Some bookings can expire.\nOnly one booking [R2]."
            }
            run.advise(desk.models,preview:"Can all bookings be refunded?",material:ReviewMaterial(work:{
                var sample = WorkEvidence.Snapshot([("Git filtered @ 00000000",String(repeating:"x",count:7000)),
                    ("Git birch-web @ abcdef12","Seat list"),("Meeting","One booking")],investigate:{ [(title,"Another booking")] })
                sample.changes = ["Git birch-web @ abcdef12":self.screen,"Git filtered @ 00000000":self.screen]
                return sample
            },turnID:turn))
            try await settle(run)
            XCTAssertEqual(run.requests.count,2)
            XCTAssertNil(run.change)
            XCTAssertNil(run.investigation?.change)
            XCTAssertNil(run.advice(for:turn)?.change)
        }
    }

    func testShowChangeRecognizesAnAdmittedScreenDependency() async throws {
        for source in ["API birch-web @ abcdef12","API other-web @ abcdef12","API birch-web @ abcdef13"] {
            let desk = Desk(), run = desk.models.live
            desk.models.liveEnabled = true
            run.perform = { _,_,_,_ in "SAY: The seats shown could still be gone.\nThe list uses sample data [R2]." }
            run.advise(desk.models,preview:"Booking is easy.",material:ReviewMaterial(work:{
                let title = "Git birch-web @ abcdef12"
                var sample = WorkEvidence.Snapshot([(title,"Seat list"),(source,"Sample data")])
                sample.changes[title] = self.screen
                return sample
            },turnID:UUID()))
            try await settle(run)
            XCTAssertEqual(run.change,source == "API birch-web @ abcdef12" ? screen : nil)
        }
    }

    func testShowChangeRequiresUnambiguousSource() async throws {
        let desk = Desk(), run = desk.models.live
        desk.models.liveEnabled = true
        run.perform = { _,_,_,_ in "SAY: The bookings can conflict.\nDifferent screens [R1] [R2]." }
        run.advise(desk.models,preview:"Booking is easy.",material:ReviewMaterial(work:{
            let first = "Git birch-web @ abcdef12", other = "Git birch-web @ abcdef13"
            var sample = WorkEvidence.Snapshot([(first,"A list"),(other,"A calendar")])
            sample.changes[first] = self.screen
            sample.changes[other] = .init(screen:"Calendar",trail:[],observed:"New calendar",context:"",reference:other)
            return sample
        },turnID:UUID()))
        try await settle(run)
        XCTAssertNotNil(run.spokenLine)
        XCTAssertNil(run.change)
    }

    func testShowChangeStaysWithTheEarlierReplyWhenNextSourceExpires() async throws {
        let desk = Desk(), run = desk.models.live, first = UUID(), next = UUID()
        desk.models.liveEnabled = true
        run.perform = { _,_,_,_ in "SAY: A cached list can miss recent bookings.\nThis edit reused the list [R1]." }
        for turn in [first,next] {
            run.advise(desk.models,preview:"The list is always current.",material:ReviewMaterial(currentSources:{ turn == first },work:{
                let title = "Git birch-web @ abcdef12"
                var sample = WorkEvidence.Snapshot([(title,"The seat list is reused.")])
                sample.changes[title] = self.screen
                return sample
            },turnID:turn))
            try await settle(run)
        }
        XCTAssertEqual(run.advice(for:first)?.change,screen)
        XCTAssertNil(run.advice(for:next)?.change)
    }

    func testLiveSpeaksAboutWhatPeopleCanDoInEitherSourceOrder() async throws {
        for widerFirst in [false,true] {
            let desk = Desk(), run = desk.models.live
            desk.manual = true
            desk.retaining = false
            desk.models.liveEnabled = true
            let turn = UUID(), first = "Changing how seats appear tells us little about who can move a reservation."
            let extra = "Moving a reservation could give away a seat someone else still holds."
            var held: CheckedContinuation<String,Never>?
            var calls = 0
            run.perform = { _,_,_,prompt in
                calls += 1
                let wider = prompt.contains("[R2]")
                XCTAssertTrue(prompt.contains("nontechnical"))
                XCTAssertTrue(prompt.contains("who can do what"))
                XCTAssertTrue(prompt.contains("wider change"))
                XCTAssertTrue(prompt.contains("screen readers"))
                XCTAssertEqual(prompt.contains("individual authorship unknown"),wider)
                if wider != widerFirst { return await withCheckedContinuation { held = $0 } }
                return wider ? "SAY: \(extra)\nThe wider change includes transfers [R2]." :
                    "SAY: \(first)\nThe edit concerns seat announcements [R1]."
            }
            run.advise(desk.models,preview:ModelReview.preview(claim:"Every booking change is easy.",evidence:[],live:true),
                material:ReviewMaterial(work:{ WorkEvidence.Snapshot([("Sample","Seat choice for screen readers.")],investigate:{
                    [("Wider merge","Transfer action, individual authorship unknown.")]
                }) },turnID:turn))
            for _ in 0..<100 where held == nil || run.spokenLine == nil { try await Task.sleep(for:.milliseconds(8)) }
            XCTAssertEqual(run.spokenLine,widerFirst ? extra : first)
            held?.resume(returning:widerFirst ? "SAY: \(first)\nThe edit concerns seat announcements [R1]." :
                "SAY: \(extra)\nThe wider change includes transfers [R2].")
            try await settle(run)
            XCTAssertEqual(calls,2)
            let saved = try XCTUnwrap(run.advice(for:turn))
            XCTAssertEqual(saved.line,widerFirst ? extra : first)
            XCTAssertEqual(saved.investigation?.line,widerFirst ? nil : extra)
            XCTAssertTrue(run.recommendation.contains(widerFirst ? "[R2]" : "[R1]"))
        }
    }

    func testAdditionalEvidenceCannotDelayOrReplaceTheFirstPoint() async throws {
        for action in ["complete","withdraw","interrupt","invalid","spoof","off"] {
            let desk = Desk(), run = desk.models.live
            desk.manual = true
            desk.retaining = false
            desk.models.search = action == "off" ? .off : .automatic
            desk.models.liveEnabled = true
            var pending: CheckedContinuation<String,Never>?
            let first = "A single flag can hide an available leg of the trip."
            let detail = "Seats on the last leg can still be sold separately."
            var sent = 0
            run.perform = { _,_,_,prompt in
                sent += 1
                if prompt.contains("[R2]") {
                    return await withCheckedContinuation { pending = $0 }
                }
                return "SAY: \(first)\nThe schedule displays a single flag [R1]."
            }
            let turn = UUID()
            run.advise(desk.models,preview:"Trip availability [A]",material:ReviewMaterial(work:{
                WorkEvidence.Snapshot([("Schedule","A single flag")],investigate:{
                    try? await Task.sleep(for:.milliseconds(30))
                    return [("Inventory","Separate reservations per leg")]
                })
            },turnID:turn))
            for _ in 0..<80 where pending == nil && run.busy { try await Task.sleep(for:.milliseconds(8)) }
            XCTAssertEqual(run.spokenLine,first)
            XCTAssertEqual(sent,action == "off" ? 1 : 2)
            if action == "off" { continue }
            XCTAssertTrue(run.busy)
            XCTAssertTrue(run.checkingExample)
            XCTAssertNotNil(run.firstLineMS)
            if action == "withdraw" { desk.models.liveEnabled = false }
            if action == "interrupt" { run.cancel() }
            pending?.resume(returning:"SAY: \(detail)\nThe last leg has its own reservation " + (action == "invalid" ? "[R8]." : action == "spoof" ? "[A] [R2]." : "[R2]."))
            try await settle(run)
            XCTAssertFalse(run.checkingExample)
            if action == "withdraw" { XCTAssertNil(run.advice(for:turn)); continue }
            let advice = try XCTUnwrap(run.advice(for:turn))
            XCTAssertEqual(advice.line,first)
            XCTAssertEqual(advice.investigation?.line,action == "complete" ? detail : nil)
            if action == "complete" {
                XCTAssertTrue(advice.investigation?.reason.contains("[R2]") == true)
                XCTAssertEqual(advice.evidence.count,2)
            }
        }
    }

    func testNewSourceCanLeadWhileInitialReviewIsPending() async throws {
        for action in ["late","error","denied","wrongLabel"] {
            let desk = Desk(), run = desk.models.live
            desk.retaining = false
            desk.manual = true
            desk.models.liveEnabled = true
            let id = UUID()
            let point = "A gift can be refunded to the recipient."
            var pending: CheckedContinuation<String,Error>?
            var sent = 0
            run.perform = { _,_,_,prompt in
                sent += 1
                if prompt.contains("[R2]") {
                    XCTAssertFalse(prompt.contains("WHY:"))
                    if action == "denied" { desk.models.liveEnabled = false }
                    return "SAY: \(point)\nGifts are an exception " + (action == "wrongLabel" ? "[R1]." : "[R2].")
                }
                return try await withCheckedThrowingContinuation { pending = $0 }
            }
            run.advise(desk.models,preview:ModelReview.preview(claim:"Every refund goes to the buyer.",evidence:[],live:true),
                material:ReviewMaterial(work:{ WorkEvidence.Snapshot([("Store","Refunds are allowed.")],investigate:{
                    try? await Task.sleep(for:.milliseconds(15))
                    return [("Policy","Recipients can claim gift refunds.")]
                }) },turnID:id))
            for _ in 0..<45 where sent < 2 { try await Task.sleep(for:.milliseconds(10)) }
            XCTAssertEqual(sent,2)
            let eligible = !["denied","wrongLabel"].contains(action)
            if eligible {
                XCTAssertEqual(run.spokenLine,point)
                XCTAssertNotNil(run.firstLineMS)
                XCTAssertTrue(run.recommendation.contains("[R2]"))
            } else { XCTAssertNil(run.spokenLine) }
            if action == "error" { pending?.resume(throwing:ModelReview.Failure.connection) }
            else { pending?.resume(returning:"ASK: Should we clarify who gets a refund?\nThe store allows refunds [R1].") }
            try await settle(run)
            XCTAssertTrue(run.error.isEmpty)
            if eligible {
                XCTAssertEqual(run.spokenLine,point)
                XCTAssertTrue(run.recommendation.contains("[R2]"))
                XCTAssertNil(run.investigation)
            }
            if action == "denied" { XCTAssertNil(run.advice(for:id)) }
            if action == "wrongLabel" { XCTAssertTrue(run.spokenLine?.hasSuffix("?") == true) }
        }
    }

    func testInvalidInitialReviewDoesNotDiscardAnInFlightSource() async throws {
        for action in ["valid","withdraw","invalid"] {
            let desk = Desk(), run = desk.models.live
            desk.manual = true
            desk.retaining = false
            desk.models.liveEnabled = true
            var primary: CheckedContinuation<String,Never>?
            var second: CheckedContinuation<String,Never>?
            run.perform = { _,_,_,prompt in
                if prompt.contains("[R2]") { return await withCheckedContinuation { second = $0 } }
                return await withCheckedContinuation { primary = $0 }
            }
            run.advise(desk.models,preview:"Every concert ticket can be refunded.",material:ReviewMaterial(work:{
                WorkEvidence.Snapshot([("FAQ","Ticket refunds available.")],investigate:{
                    [("Box office","Final sale tickets are excluded.")]
                })
            },turnID:UUID()))
            for _ in 0..<80 where second == nil { try await Task.sleep(for:.milliseconds(8)) }
            XCTAssertNotNil(primary)
            XCTAssertNotNil(second)
            XCTAssertEqual(run.earlyEvidence,"[R2] Box office · Final sale tickets are excluded.")
            primary?.resume(returning:"SAY: This cites a made up source.\nA bad citation [R9].")
            try await Task.sleep(for:.milliseconds(30))
            XCTAssertTrue(run.busy)
            if action == "withdraw" { desk.models.liveEnabled = false }
            let point = "Someone buying a final sale ticket cannot get a refund."
            second?.resume(returning:"SAY: \(point)\nBox office excludes final sales " + (action == "invalid" ? "[R9]." : "[R2]."))
            try await settle(run)
            XCTAssertNil(run.earlyEvidence)
            XCTAssertEqual(run.spokenLine,action == "valid" ? point : nil)
            XCTAssertEqual(run.error.isEmpty,action != "invalid")
            if action == "withdraw" { XCTAssertTrue(run.evidence.isEmpty) }
        }
    }

    func testAQuestionIsNotTheAnswerAndEvidenceOutlivesAnEarlyPass() async throws {
        for first in ["PASS","Here is a refund policy [R1].","SAY: A refund is guaranteed.\nAn invented label [R9]."] {
            let desk = Desk(), run = desk.models.live
            desk.manual = true
            desk.retaining = false
            desk.models.liveEnabled = true
            var second: CheckedContinuation<String,Never>?
            run.perform = { _,_,_,prompt in
                if prompt.contains("[R2]") { return await withCheckedContinuation { second = $0 } }
                return first
            }
            run.advise(desk.models,preview:"Are final sale tickets refundable?",material:ReviewMaterial(
                heardQuestion:"Are final sale tickets refundable?",work:{
                    WorkEvidence.Snapshot([("FAQ","Ticket refunds available.")],investigate:{
                        try? await Task.sleep(for:.milliseconds(35))
                        return [("Box office","Final sale tickets are excluded.")]
                    })
                },turnID:UUID()))
            for _ in 0..<70 where second == nil && run.busy { try await Task.sleep(for:.milliseconds(8)) }
            XCTAssertEqual(run.earlyEvidence,"[R2] Box office · Final sale tickets are excluded.")
            let point = "Final sale tickets are not refundable."
            second?.resume(returning:"SAY: \(point)\nThe box office excludes final sales [R2].")
            try await settle(run)
            XCTAssertEqual(run.spokenLine,point)
            XCTAssertTrue(run.recommendation.contains("[R2]"))
            XCTAssertFalse(run.quiet)
        }
    }

    func testOnlyTheNewSourceRevealsAnException() async throws {
        let desk = Desk(), run = desk.models.live
        desk.manual = true
        desk.retaining = false
        desk.models.liveEnabled = true
        desk.manualSources = [("Policy","Concert tickets for student groups require manual approval.")]
        desk.meeting.coach.add("Concert tickets can be booked online.",source:"FAQ")
        run.perform = { _,_,_,prompt in
            if prompt.contains("[D1]") {
                return "SAY: A student group would still need approval after booking.\nThe policy requires manual approval for groups [D1]."
            }
            return "PASS"
        }
        desk.hear("All concert tickets can be confirmed online immediately.")
        try await settle(run)
        XCTAssertEqual(run.requests.count,1)
        XCTAssertTrue(run.requests.first?.contains("[D1] Policy") == true)
        XCTAssertFalse(run.requests.first?.contains("LOOKUP") == true)
        XCTAssertTrue(run.spokenLine?.contains("student group") == true)
        XCTAssertTrue(run.recommendation.contains("[D1]"))
        let advice = try XCTUnwrap(run.advice(for:try XCTUnwrap(run.turnID)))
        XCTAssertEqual(advice.spokenExample,"The policy requires manual approval for groups.")
        XCTAssertEqual(LiveSupport(advice:advice,copy:{ _ in }).title,"Show source")
        XCTAssertFalse(run.quiet)
        XCTAssertNil(run.investigation)
    }

    func testSpokenCorrectionCancelsAnExampleAlreadyInFlight() async throws {
        let desk = Desk(), run = desk.models.live
        desk.manual = true
        desk.retaining = false
        desk.models.liveEnabled = true
        desk.manualSources = [("Rules","New concert tickets allow late refunds for gifts.")]
        desk.meeting.coach.add("Concert tickets cannot be refunded after the show.",source:"FAQ")
        var pending: CheckedContinuation<String,Never>?
        run.perform = { _,_,_,prompt in
            if prompt.contains("[D1]") { return await withCheckedContinuation { pending = $0 } }
            return "ASK: Are gifts also excluded from refunds?\nThe FAQ gives a single cutoff [A]."
        }
        desk.hear("Concert tickets never allow late refunds.",speaker:.others)
        let id = try XCTUnwrap(desk.meeting.turns.last?.id)
        for _ in 0..<100 where pending == nil { try await Task.sleep(for:.milliseconds(10)) }
        XCTAssertNotNil(pending)
        desk.hear("Not anymore.",speaker:.others)
        pending?.resume(returning:"SAY: A gift may qualify for a later refund.\nThe rules make an exception [D1].")
        try await settle(run)
        XCTAssertNil(run.advice(for:id)?.investigation)
        XCTAssertNotEqual(run.turnID,id)
    }

    func testLocalSpeakerGetsTheSameGroundedChallengeAsOtherSpeakers() async throws {
        for speaker in [Speaker.you,.typed,.others] {
            let desk = Desk(), run = desk.models.live
            desk.manual = true
            desk.retaining = false
            desk.models.liveEnabled = true
            var prompts: [String] = []
            run.perform = { _,_,_,prompt in
                prompts.append(prompt)
                return prompts.count == 1 ? "PASS" :
                    "SAY: Let’s count people at the door so families don’t get counted as one.\nA single pass can admit a whole family, so a scan counts passes, not people."
            }
            desk.hear("One pass admits a whole family.",speaker:.others)
            try await settle(run)
            desk.hear("I think our scan count tells us exactly how many people came.",speaker:speaker)
            try await settle(run)
            XCTAssertEqual(prompts.count,2)
            let prompt = try XCTUnwrap(prompts.last)
            XCTAssertTrue(prompt.contains("One pass admits a whole family."))
            XCTAssertTrue(prompt.contains("our scan count"))
            XCTAssertTrue(prompt.contains("including the user"))
            XCTAssertTrue(prompt.contains("no prior knowledge"))
            XCTAssertEqual(run.spokenLine,"Let’s count people at the door so families don’t get counted as one.")
            XCTAssertTrue(run.recommendation.contains("whole family"))
            XCTAssertTrue(desk.records.isEmpty)
        }
    }

    func testEarlierStatementVisibleWhileWaitingForAnUnrelatedDomainReview() async throws {
        for speaker in [Speaker.typed,.others] {
            let desk = Desk(), run = desk.models.live
            desk.retaining = false
            desk.manual = true
            desk.models.liveEnabled = true
            run.perform = { _,_,_,_ in "PASS" }
            desk.hear("A family pass can include several guests on one ticket.",speaker:speaker)
            try await settle(run)
            desk.hear("We can count guests by scanning one family pass.",speaker:speaker)
            XCTAssertTrue(run.busy)
            XCTAssertTrue(run.earlier?.contains("several guests") == true)
            XCTAssertTrue(run.evidence.isEmpty)
            try await settle(run)
            XCTAssertNil(run.earlier)
            desk.hear("We can use the monthly revenue forecast.",speaker:speaker)
            XCTAssertNil(run.earlier)
            desk.models.liveEnabled = false
            XCTAssertNil(run.earlier)
        }
    }

    func testDeeperCaseUsesAnotherRelevantSourceOutsideSoftware() async throws {
        let desk = Desk(), run = desk.models.live
        desk.manual = true
        desk.retaining = false
        desk.models.liveEnabled = true
        desk.manualSources = [("Handbook","Refunds for concert tickets may go to a gift recipient.\nPayroll approvals require signatures.")]
        desk.meeting.coach.add("Concert tickets allow refunds until the show.",source:"FAQ")
        run.perform = { _,_,_,prompt in
            XCTAssertFalse(prompt.contains("Payroll"))
            if prompt.contains("[D1]") {
                XCTAssertTrue(prompt.contains("gift recipient"))
                return "SAY: The gift recipient could receive the refund instead of the buyer.\nThe handbook allows both [D1]."
            }
            return "ASK: Who receives a refund for a ticket bought as a gift?\nThe policy specifies when refunds are allowed [A]."
        }
        desk.hear("All concert ticket refunds should go to the buyer.")
        try await settle(run)
        XCTAssertEqual(run.requests.count,1)
        XCTAssertTrue(run.spokenLine?.contains("gift recipient") == true)
        XCTAssertTrue(run.recommendation.contains("[D1]"))
        XCTAssertNil(run.investigation)
        XCTAssertTrue(run.sources.isEmpty)
        XCTAssertEqual(run.evidence.count,2)
        desk.models.liveEnabled = false
        XCTAssertNil(run.investigation)
        XCTAssertTrue(run.evidence.isEmpty)
    }

    func testSlowDocumentSearchRunsOnceAndDoesNotBlockTheFirstPoint() async throws {
        let desk = Desk(), run = desk.models.live
        desk.manual = true
        desk.retaining = false
        desk.models.liveEnabled = true
        desk.manualSources = [("Policy","Concert tickets for student groups require manual approval.")]
        desk.meeting.coach.add("Concert tickets can be booked online.",source:"FAQ")
        let search = expectation(description:"one scoped lookup")
        search.assertForOverFulfill = true
        run.searchDocuments = { query,documents,subject in
            search.fulfill()
            try await Task.sleep(for:.milliseconds(500))
            return try await ReviewSearch.find(query,in:documents,subject:subject)
        }
        run.perform = { _,_,_,prompt in
            if prompt.contains("[D1]") {
                return "SAY: Student groups still need approval.\nThe policy requires approval for groups [D1]."
            }
            return "SAY: Booking online doesn't guarantee immediate confirmation.\nThe FAQ covers booking only [A]."
        }
        desk.hear("All concert tickets can be confirmed online immediately.")
        try await settle(run)
        await fulfillment(of:[search],timeout:1)
        XCTAssertLessThan(try XCTUnwrap(run.firstLineMS),400)
        XCTAssertEqual(run.requests.count,2)
        XCTAssertFalse(run.requests[0].contains("[D1]"))
        XCTAssertTrue(run.investigation?.reason.contains("[D1]") == true)
        let advice = try XCTUnwrap(run.advice(for:try XCTUnwrap(run.turnID)))
        XCTAssertEqual(advice.spokenExample,"The policy requires approval for groups.")
    }

    func testEarlyDocumentCannotBeIgnoredOrTurnedIntoAnotherLookup() async throws {
        for suffix in ["[A].","[D2].","LOOKUP"] {
            let desk = Desk(), run = desk.models.live
            desk.manual = true
            desk.retaining = false
            desk.models.liveEnabled = true
            desk.manualSources = [("Policy","Concert tickets for student groups require manual approval.")]
            desk.meeting.coach.add("Concert tickets can be booked online.",source:"FAQ")
            run.perform = { _,_,_,prompt in
                XCTAssertTrue(prompt.contains("[D1] Policy"))
                return suffix == "LOOKUP" ? "LOOKUP student groups" :
                    "SAY: All groups can book tickets immediately.\nOnline booking is available " + suffix
            }
            desk.hear("All concert tickets can be confirmed online immediately.")
            try await settle(run)
            XCTAssertEqual(run.requests.count,1)
            XCTAssertNil(run.spokenLine)
            XCTAssertFalse(run.error.isEmpty)
        }
    }

    func testEarlyDocumentRetractionDiscardsThePendingReply() async throws {
        let desk = Desk(), run = desk.models.live
        desk.models.liveEnabled = true
        var current = true
        var pending: CheckedContinuation<String,Never>?
        let material = ReviewMaterial(documents:[("Rules","Concert tickets for groups require approval.")],
            evidenceCount:1,subject:Coach.liveSubject("Concert tickets",projects:[]),
            currentSources:{ current },turnID:UUID(),
            passages:["Concert tickets are sold online."])
        run.perform = { _,_,_,prompt in
            XCTAssertTrue(prompt.contains("[D1] Rules"))
            return await withCheckedContinuation { pending = $0 }
        }
        run.advise(desk.models,preview:"Can everyone book concert tickets online?",material:material)
        for _ in 0..<80 where pending == nil { try await Task.sleep(for:.milliseconds(8)) }
        XCTAssertNotNil(pending)
        current = false
        pending?.resume(returning:"SAY: Groups still need approval.\nApproval is required [D1].")
        try await settle(run)
        XCTAssertNil(run.spokenLine)
        XCTAssertTrue(run.evidence.isEmpty)
    }

    func testPreparedExplanationIsImmediateAndBoundToOneTurn() async throws {
        for speaker in [Speaker.typed,.others] {
            for mark in [true,false] {
                let desk = desk(), run = desk.models.live
                desk.manual = speaker == .typed
                desk.models.liveEnabled = true
                var calls = 0, lookups = 0
                desk.inspectWork = { _,_,_,_ in
                    lookups += 1
                    return [("Order","Sample shipments"),("Schema","One order status")]
                }
                run.perform = { [paired] _,_,_,_ in calls += 1; return calls == 1 ? paired : "PASS" }
                desk.hear("The order can always use a single delivery status.",speaker:speaker)
                try await settle(run)
                let first = try XCTUnwrap(run.turnID)
                if mark { desk.asked() }
                let start = ContinuousClock.now
                desk.hear("Why?",speaker:speaker)
                let elapsed = start.duration(to:.now)
                XCTAssertFalse(run.busy)
                XCTAssertTrue(run.spokenLine?.contains("second box") == true)
                XCTAssertLessThan(elapsed,.milliseconds(100))
                XCTAssertTrue(run.requests.isEmpty)
                XCTAssertEqual(run.evidence.count,2)
                XCTAssertTrue(run.recommendation.contains("[R2]"))
                XCTAssertEqual(run.history[first]?.raised,mark)
                XCTAssertEqual(run.turnID,desk.meeting.turns.last?.id)
                XCTAssertEqual(calls,1)
                XCTAssertEqual(lookups,1)
                XCTAssertFalse(desk.meeting.history.joined().contains("second box"))
                print("Prepared why",speaker,mark,elapsed)
                desk.hear("Why?",speaker:speaker)
                try await settle(run)
                XCTAssertEqual(calls,2)
                XCTAssertTrue(run.quiet)
            }
        }
    }

    func testReindexAndRetryApplyTheSameLiveSubject() async throws {
        for text in ["Did Casey actually make UI edits?", "Casey's UI edits look easy.", "Casey says the UI changes are quick.", "Casey asks about UI edits."] {
            let desk = Desk(), run = desk.models.live
            desk.retaining = false
            desk.manual = true
            desk.holdContext = true
            desk.models.liveEnabled = true
            var requests = [String]()
            run.perform = { _,_,_,prompt in requests.append(prompt); return "PASS" }
            desk.hear(text)
            try await settle(run)
            desk.manualSources = [("Notes","Casey sent a PDF.\nTaylor says the PDF is ready.\nTaylor asks for a PDF.\nCasey updated the UI in the guest list.")]
            desk.rebuild()
            for _ in 0..<100 where desk.indexing { try await Task.sleep(for:.milliseconds(10)) }
            desk.reviewLastTurn()
            try await settle(run)
            let prompt = try XCTUnwrap(requests.last)
            XCTAssertFalse(prompt.contains("PDF"),text)
            XCTAssertTrue(prompt.contains("guest list"),text)
            XCTAssertEqual(run.evidence.count,1,text)
        }
    }

    func testPreparedExplanationInvalidation() async throws {
        for change in ["disable","revision","correction","switch","topic","intervening","dismiss","provider","model","project"] {
            let desk = desk(), run = desk.models.live
            desk.manual = true
            desk.models.liveEnabled = true
            var calls = 0
            run.perform = { [paired] _,_,_,_ in calls += 1; return calls == 1 ? paired : "PASS" }
            desk.hear("The order can always use one delivery status.")
            try await settle(run)
            var next = "Why?"
            switch change {
            case "disable": desk.models.liveEnabled = false; desk.models.liveEnabled = true
            case "revision": desk.rebuild()
            case "correction": next = "We actually split the shipments. Someone asked why?"
            case "switch": desk.clearSources()
            case "topic": next = "New topic, why?"
            case "intervening": desk.hear("Okay.")
            case "dismiss": desk.meeting.dismiss(); desk.refresh()
            case "provider": desk.models.provider = .apple; desk.models.liveEnabled = true
            case "model": desk.models.model = "alternate"; desk.models.liveEnabled = true
            case "project": desk.project = "new-team"
            default: break
            }
            desk.hear(next)
            try await settle(run)
            XCTAssertEqual(calls,2,change)
            XCTAssertNil(run.spokenLine,change)
        }
    }

    func testLiveDoesNotUseAnUnrelatedArtifactAsProof() async throws {
        for speaker in [Speaker.typed,.others] {
            for relevant in [true,false] {
                let desk = Desk(), run = desk.models.live
                desk.retaining = false
                desk.manual = speaker == .typed
                desk.models.liveEnabled = true
                var coach = Coach()
                for file in ["the PDF export","a product tour","the release calendar","a slide deck"] {
                    coach.add("Casey made edits to " + file + " for Acorn.",source:"Notes")
                }
                if relevant { coach.add("Casey edited the UI for choosing a slot.",source:"Changes") }
                desk.meeting.coach = coach
                var seen = ""
                run.perform = { _,_,_,prompt in seen = prompt; return "PASS" }
                desk.hear("Did Casey actually make UI edits for Acorn?",speaker:speaker)
                try await settle(run)
                XCTAssertFalse(seen.contains("export") || seen.contains("tour") || seen.contains("deck"))
                XCTAssertEqual(seen.contains("[A] Changes"),relevant)
                XCTAssertEqual(run.evidence.count,relevant ? 1 : 0)
                XCTAssertFalse(seen.contains("[B]"))
            }
        }
    }

    func testLocalLiveCitationsWhenWorkIsAvailable() async throws {
        let desk = desk(), run = desk.models.live
        desk.models.provider = .apple
        desk.manual = true
        desk.models.liveEnabled = true
        var input = ""
        run.perform = { _,_,_,prompt in
            input = prompt
            return "SAY: Booking real slots could need more work.\nThe schedule uses sample slots [R2]."
        }
        desk.hear(claim)
        try await settle(run)
        XCTAssertTrue(input.contains("Use a supplied Git label in the reason"))
        XCTAssertFalse(input.contains("No digits."))
        XCTAssertTrue(run.recommendation.contains("[R2]"))
    }

    func testMeetingDoesNotSuggestAskingTheQuestionJustHeard() async throws {
        let desk = Desk(), run = desk.models.live
        desk.retaining = false
        desk.manual = true
        desk.models.liveEnabled = true
        let line = "Should a manager remove the courier from dispatch?"
        run.perform = { _,_,_,_ in "ASK: " + line + "\nDispatch needs an owner." }
        desk.hear(line,speaker:.others)
        try await settle(run)
        XCTAssertTrue(run.quiet)
        XCTAssertNil(run.spokenLine)
        run.perform = { _,_,_,_ in "ASK: What happens to packages already assigned to the courier?\nRemoving a courier may leave deliveries unassigned." }
        desk.hear("Should dispatch remove the courier right now?",speaker:.others)
        try await settle(run)
        XCTAssertTrue(run.spokenLine?.contains("packages") == true)
    }

    func testLiveExplanationSurvivesAcknowledgementAndRaisedSuggestion() async throws {
        for marked in [false,true] {
            let desk = Desk(), run = desk.models.live
            desk.retaining = false
            desk.manual = true
            desk.models.liveEnabled = true
            let line = "A half empty room still costs us the full rental fee."
            var prompts = [String]()
            run.perform = { _,_,_,prompt in
                prompts.append(prompt)
                return "SAY: \(line)\nRent stays fixed when attendance drops."
            }
            desk.hear("Hiring a larger room will always increase our margin.")
            try await settle(run)
            if marked { desk.asked() }
            desk.hear("Okay")
            desk.hear("Why?")
            try await settle(run)
            XCTAssertEqual(prompts.count,2)
            XCTAssertTrue(prompts.last?.contains(line) == true)
            XCTAssertEqual(prompts.last?.contains("not confirmed spoken"),!marked)
            XCTAssertTrue(run.quiet)
        }
    }

    func testLiveReasoningRetainsComparisonForWhyWithoutClaimingItWasSaid() async throws {
        for speaker in [Speaker.typed,.others] {
            let desk = desk(), run = desk.models.live
            desk.repositories += ["org/maple-api","org/rose-web"]
            desk.updateCatalog([])
            desk.manual = speaker == .typed
            desk.models.liveEnabled = true
            var prompts = [String](), searches = [String]()
            let start = "Morgan made a UI change quickly so all changes in Birch or Maple are simple."
            let line = "The demo shows sample bookings, so saving changes may take longer."
            desk.inspectWork = { [facts] _,text,project,repos in
                XCTAssertNil(project)
                if text.hasPrefix("New topic") {
                    XCTAssertFalse(text.contains("Morgan"))
                    return []
                }
                XCTAssertEqual(repos,["example/birch-studio","example/birch-web","org/maple-api"])
                searches.append(text)
                return facts
            }
            run.perform = { _,_,_,prompt in
                prompts.append(prompt)
                if prompts.count == 1 { return "SAY: \(line)\nThe schedule uses a fake route [R2]." }
                if prompts.count == 2 { return "SAY: An overlapping reservation could look free until the server checks it.\nThe fake route cannot establish real availability [R2]." }
                return "PASS"
            }
            desk.hear(start,speaker:speaker)
            try await settle(run)
            desk.hear(speaker == .typed ? "Morgan asked why?" : "Why?",speaker:speaker)
            try await settle(run)
            XCTAssertEqual(prompts.count,2)
            XCTAssertEqual(searches.count,2)
            XCTAssertTrue(searches.last?.contains(start) == true)
            let prompt = try XCTUnwrap(prompts.last)
            XCTAssertTrue(prompt.contains("birch, maple"))
            XCTAssertTrue(prompt.contains(line))
            XCTAssertTrue(prompt.contains("not confirmed spoken"))
            XCTAssertTrue(prompt.contains("[R2]"))
            XCTAssertTrue(desk.wording.contains("overlapping"))
            XCTAssertNil(desk.project)
            desk.hear("New topic: our suppliers are changing their shipping dates.",speaker:speaker)
            try await settle(run)
            XCTAssertFalse(prompts.last?.contains(line) == true)
            XCTAssertFalse(prompts.last?.contains(start) == true)
        }
    }

    func testLiveReasoningDoesNotEchoEarlierAdviceOrTreatItAsTestimony() async throws {
        let desk = Desk(), run = desk.models.live
        desk.retaining = false
        desk.manual = true
        desk.models.liveEnabled = true
        var requests = [String]()
        let line = "Lower rent could still cost more if customers stop visiting."
        run.perform = { _,_,_,prompt in
            requests.append(prompt)
            return "SAY: \(line)\nThe comparison ignores lost sales."
        }
        desk.hear("The new store has lower rent so moving saves money.")
        try await settle(run)
        desk.hear("How so?")
        try await settle(run)
        XCTAssertEqual(requests.count,2)
        XCTAssertTrue(requests.last?.contains(line) == true)
        XCTAssertTrue(desk.wording.isEmpty)
        XCTAssertTrue(run.quiet)
        XCTAssertEqual(desk.meeting.exchange?.question ?? "","")
    }

    func testCheckFollowsSelectedModelOnlyOnExplicitInvestigation() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName:suite))
        defer { defaults.removePersistentDomain(forName:suite) }
        defaults.set(false,forKey:"codexInvestigate")
        let desk = Desk(defaults:defaults), check = desk.check, settings = desk.models
        check.preference = "-"
        check.useModel = false
        let run = settings.checkRun
        var sent: [ModelReview.Provider] = []
        run.perform = { provider,model,key,_ in
            XCTAssertEqual(model,settings.model)
            XCTAssertEqual(key,settings.key)
            sent.append(provider)
            return "No material objection."
        }
        for provider in [ModelReview.Provider.codex,.openAI,.anthropic,.apple,.codex] {
            settings.provider = provider
            if provider == .openAI || provider == .anthropic {
                settings.model = "selected-model"
                settings.key = "fixture-" + provider.rawValue
            }
            settings.search = provider == .openAI ? .off : .automatic
            XCTAssertTrue(run.answer.isEmpty)
            let count = sent.count
            desk.receive(Selection(text:claim,notice:nil))
            try await settle(run)
            XCTAssertEqual(sent.count,count)
            check.analyze(claim,desk:desk,explicit:true)
            try await settle(run)
            XCTAssertEqual(sent.count,count + 1)
            XCTAssertEqual(sent.last,provider)
            XCTAssertEqual(run.answer,"No material objection.")
            XCTAssertFalse(settings.liveEnabled)
        }
    }

    func testCheckIgnoresUnchangedSettingsButCancelsBeforeChangingProviders() async throws {
        let desk = desk(), settings = desk.models
        desk.manual = true
        settings.liveEnabled = true
        let grant = settings.authorization
        let model = settings.model
        settings.model = model
        settings.provider = .codex
        settings.search = .automatic
        XCTAssertEqual(settings.authorization,grant)
        XCTAssertTrue(settings.liveEnabled)
        desk.check.inventory = { discovery in
            try? await Task.sleep(for:.milliseconds(50))
            return await DeploymentInventory.read(discovery.providers,query:discovery,run:DeploymentInventoryTests.fixture)
        }
        settings.checkRun.perform = { _,_,_,_ in XCTFail("Stale request"); return "" }
        desk.check.analyze("Move everything from Vercel and Railway to Cloudflare.",desk:desk,explicit:true)
        XCTAssertTrue(desk.check.searching)
        settings.provider = .anthropic
        settings.key = "fixture-key"
        settings.provider = .codex
        XCTAssertFalse(settings.liveEnabled)
        for _ in 0..<100 where desk.check.searching { try await Task.sleep(for:.milliseconds(10)) }
        XCTAssertNotNil(desk.check.report)
        XCTAssertFalse(settings.checkRun.busy)
        XCTAssertTrue(settings.checkRun.requests.isEmpty)
    }

    func testCheckPreviewWaitsForApprovalAndNeverAutoSends() async throws {
        let desk = desk(), check = desk.check, settings = desk.models
        settings.provider = .anthropic
        settings.key = "fixture"
        settings.search = .preview
        settings.checkRun.perform = { _,_,_,_ in XCTFail("Sent before approval"); return "" }
        desk.receive(Selection(text:claim,notice:nil))
        XCTAssertFalse(check.showingPreview)
        XCTAssertEqual(settings.checkAction,"Preview request…")
        check.analyze(claim,desk:desk,explicit:true)
        XCTAssertTrue(check.showingPreview)
        XCTAssertTrue(check.reviewPreview.contains(claim))
        XCTAssertTrue(settings.checkRun.requests.isEmpty)
        check.clear()
        XCTAssertFalse(check.showingPreview)
    }

    func testCheckMissingCredentialsOpensSetupWithoutSending() async throws {
        let desk = desk()
        let settings = desk.models
        settings.provider = .anthropic
        settings.checkRun.perform = { _,_,_,_ in XCTFail("No key"); return "" }
        desk.check.analyze(claim,desk:desk,explicit:true)
        XCTAssertTrue(desk.showingSettings)
        XCTAssertFalse(settings.checkRun.busy)
        XCTAssertTrue(settings.checkRun.requests.isEmpty)
    }

    func testUnnamedClaimUsesRealModelPathAndAttributableWorkOnlyOnExplicitCheck() async throws {
        let desk = desk(), settings = desk.models
        XCTAssertEqual(settings.provider,.codex)
        XCTAssertEqual(settings.checkAction,"Investigate")
        XCTAssertFalse(settings.liveEnabled)
        var requests: [String] = []
        desk.inspectWork = { [facts,claim] _,text,scope,repos in
            XCTAssertTrue(text.contains(claim))
            XCTAssertNil(scope)
            XCTAssertEqual(repos.count,2)
            return facts
        }
        settings.checkRun.perform = { [answer] provider,_,key,prompt in
            XCTAssertEqual(provider,.codex)
            XCTAssertEqual(key,"")
            requests.append(prompt)
            return answer
        }
        desk.receive(Selection(text:claim,notice:nil))
        XCTAssertFalse(settings.checkRun.busy)
        XCTAssertTrue(requests.isEmpty)
        XCTAssertTrue(settings.checkRun.sources.isEmpty)
        desk.check.analyze(claim,desk:desk,explicit:true)
        try await settle(settings.checkRun)
        XCTAssertEqual(requests.count,1)
        let prompt = try XCTUnwrap(requests.first)
        XCTAssertTrue(prompt.contains("[R2] API"))
        XCTAssertTrue(prompt.contains("fake route"))
        XCTAssertFalse(prompt.contains("at the end of that time"))
        XCTAssertEqual(settings.checkRun.sources.count,3)
        XCTAssertEqual(settings.checkRun.answer,answer)
        XCTAssertNil(desk.current.project)
        XCTAssertTrue(desk.records.isEmpty)
        desk.check.clear()
        XCTAssertTrue(settings.checkRun.sources.isEmpty)
        XCTAssertTrue(settings.checkRun.answer.isEmpty)
    }

    func testTextOnlyDoesNotInspectWorkAndCannotInventSources() async throws {
        let desk = desk(), run = desk.models.checkRun
        desk.inspectWork = { _,_,_,_ in XCTFail("Unexpected folder search"); return [] }
        run.perform = { _,_,_,_ in "The API already exists [Z]." }
        desk.check.preference = "-"
        desk.check.analyze(claim,desk:desk,explicit:true)
        try await settle(run)
        XCTAssertTrue(run.answer.isEmpty)
        XCTAssertFalse(run.error.isEmpty)
        XCTAssertTrue(run.sources.isEmpty)
    }

    func testStaleWorkCannotStartProviderAfterRevocationOrClear() async throws {
        for clear in [true,false] {
            let desk = desk(), run = desk.models.checkRun
            desk.inspectWork = { [facts] _,_,_,_ in
                try? await Task.sleep(for:.milliseconds(320))
                return facts
            }
            run.perform = { _,_,_,_ in XCTFail("Stale request"); return "" }
            desk.check.analyze(claim,desk:desk,explicit:true)
            try await Task.sleep(for:.milliseconds(235))
            if clear { desk.check.clear() } else { desk.models.provider = .anthropic }
            try await Task.sleep(for:.milliseconds(350))
            XCTAssertFalse(run.busy)
            XCTAssertTrue(run.sources.isEmpty)
            XCTAssertTrue(run.requests.isEmpty)
        }
    }

    func testLiveRebuttalUsesActualQuestionAndFreshWorkWithoutResendingOnIndex() async throws {
        for speaker in [Speaker.typed,.others] {
            let desk = desk(), run = desk.models.live
            desk.manual = true
            desk.models.liveEnabled = true
            var sent: [String] = []
            run.perform = { [answer] _,_,_,prompt in
                sent.append(prompt)
                return sent.count == 1 ? answer : "The speaker has now narrowed the estimate to the schedule layout [R1]. No further objection."
            }
            desk.hear(claim,speaker:speaker)
            try await settle(run)
            XCTAssertEqual(run.answer,answer)
            desk.rebuild()
            try await Task.sleep(for:.milliseconds(50))
            XCTAssertEqual(run.answer,answer)
            desk.asked()
            desk.hear("I was only estimating frontend layout changes.",speaker:speaker)
            try await settle(run)
            XCTAssertEqual(sent.count,2)
            XCTAssertTrue(sent.last?.contains(claim) == true)
            XCTAssertTrue(sent.last?.contains("Which booking actions") == true)
            XCTAssertTrue(sent.last?.contains("only estimating") == true)
            XCTAssertNil(run.question)
            desk.reset()
            XCTAssertTrue(run.answer.isEmpty)
            XCTAssertTrue(run.sources.isEmpty)
        }
    }

    func testJoinActionInEveryWorkspaceAndRejoinAfterDeparture() async throws {
        _ = NSApplication.shared
        let desk = desk(), now = Date()
        let event = Appointment(title:"Design review",start:now - 300,end:now + 600,
                                joinURL:URL(string:"https://meet.google.com/abc-defg-hij"))
        var opened: [URL] = []
        desk.readAgenda = { _ in [event] }
        desk.openMeeting = { opened.append($0); return true }
        desk.manual = true
        desk.draft = "Keep these notes"
        desk.refreshAgenda(now)
        await desk.agendaTask?.value
        func buttons(_ view: NSView) -> [NSButton] {
            view.subviews.compactMap { $0 as? NSButton } + view.subviews.flatMap(buttons)
        }
        func checkAction(_ expected: String, for target: Appointment) throws {
            let host = NSHostingView(rootView:Workspace(desk:desk))
            let size = host.fittingSize
            let window = NSWindow(contentRect:NSRect(origin:.zero,size:size),styleMask:.borderless,backing:.buffered,defer:false)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            XCTAssertEqual(size.width,desk.surface == .memory ? 844 : 536,accuracy:1)
            XCTAssertLessThanOrEqual(size.height,740)
            let controls = buttons(host).filter { $0.isEnabled && !$0.isHiddenOrHasHiddenAncestor }
            let frames = controls.map { host.convert($0.bounds,from:$0) }
            XCTAssertEqual(desk.joinLabel(target),expected)
            // SwiftUI draws its button text separately. Press the trailing control
            // directly under the tab bar and check the actual URL it dispatches.
            let top = frames.map(\.midY).min() ?? 0
            let index = try XCTUnwrap(frames.firstIndex {
                (30...60).contains($0.midY - top) && $0.midX > size.width - 90
            },"Missing \(expected) on \(desk.surface)")
            let count = opened.count
            controls[index].performClick(nil)
            XCTAssertEqual(opened.count,count + 1)
            XCTAssertEqual(opened.last,target.actionURL)
        }
        XCTAssertTrue(opened.isEmpty)
        for (index,surface) in Desk.Surface.allCases.enumerated() {
            desk.surface = surface
            try checkAction(index == 0 ? "Join" : "Rejoin",for:event)
            XCTAssertEqual(desk.surface,surface)
        }
        let invite = Appointment(title:"Planning",start:event.start,end:event.end,
                                 calendarInvite:"https://www.google.com/calendar/event?eid=syntheticToken")
        desk.readAgenda = { _ in [invite,event] }
        desk.refreshAgenda(now)
        await desk.agendaTask?.value
        XCTAssertEqual(desk.meetingCues.first?.event,event)
        desk.readAgenda = { _ in [invite] }
        desk.refreshAgenda(now)
        await desk.agendaTask?.value
        for surface in Desk.Surface.allCases {
            desk.surface = surface
            try checkAction("Open invite",for:invite)
            XCTAssertEqual(desk.surface,surface)
        }
        XCTAssertEqual(desk.draft,"Keep these notes")
        desk.readAgenda = { _ in [event] }
        desk.refreshAgenda(now)
        await desk.agendaTask?.value
        desk.reset()
        desk.surface = .live
        desk.finishCall()
        XCTAssertTrue(desk.ended)
        try checkAction("Rejoin",for:event)
        XCTAssertNil(desk.audio.status)
    }

    func testExpandedAssessmentFitsAlongsideMeetingControls() async throws {
        let desk = desk(), run = desk.models.live
        desk.manual = true
        desk.models.liveEnabled = true
        let response = String(repeating:"A booking screen with mock data cannot establish how long the real integration takes. ", count:8) + answer
        run.perform = { _,_,_,_ in response }
        desk.hear(claim,speaker:.typed)
        try await settle(run)
        XCTAssertEqual(run.question,"Which booking actions already work for a signed-in user?")
        desk.show(.evidence)
        XCTAssertTrue(desk.expanded)
        let size = NSHostingView(rootView:Workspace(desk:desk)).fittingSize
        XCTAssertEqual(size.width,536,accuracy:1)
        XCTAssertLessThanOrEqual(size.height,740)
        XCTAssertGreaterThan(size.height,450)
        desk.surface = .check
        XCTAssertEqual(NSHostingView(rootView:Workspace(desk:desk)).fittingSize.width,size.width,accuracy:1)
    }

    func testOrdinaryTypedClaimOutsideRuleListGetsAnAssessment() async throws {
        let desk = desk(), run = desk.models.live
        desk.manual = true
        desk.models.liveEnabled = true
        run.perform = { _,_,_,_ in "The schedule uses a fake route [R2]." }
        desk.hear("Our booking calendar reflects every branch opening instantly.")
        try await settle(run)
        XCTAssertFalse(run.answer.isEmpty)
        XCTAssertNil(run.question)
    }

    func testTextOnlySurvivesRename() async throws {
        let desk = Desk()
        desk.check.preference = "-"
        desk.projects = ["Quillbird"]
        desk.repositories = ["two/Quillbird"]
        var called = false
        desk.check.fetch = { _ in called = true; return ([], "") }
        desk.models.checkRun.perform = { _,_,_,_ in "Only the claim is available." }
        desk.check.analyze("The invoice export is ready.",desk:desk,explicit:true)
        try await settle(desk.models.checkRun)
        desk.rename(desk.current.id,voice:1,name:"Sam")
        XCTAssertEqual(desk.check.preference,"-")
        desk.receive(Selection(text:"Quillbird always approves refunds.",notice:nil))
        try await Task.sleep(for:.milliseconds(25))
        XCTAssertFalse(called)
    }
    func testCannotMixArchivedAndCurrentOwners() async throws {
        let desk = Desk(), fixture = WorkEvidenceTests()
        defer { try? fixture.tearDownWithError() }
        try fixture.fixture("two/Quillbird",files:["prototype/other.tsx":""])
        desk.workRoot = fixture.root
        desk.repositories = ["two/Quillbird"]
        desk.updateCatalog([])
        var prior = Conversation()
        prior.project = "github:one/quillbird"
        prior.turns = [Turn("We agreed to ship the invoice export Friday.",speaker:.others)]
        desk.records = [prior]
        desk.check.preference = prior.project!
        desk.check.fetch = { _ in XCTFail("Unexpected fetch"); return ([], "") }
        desk.models.checkRun.perform = { _,_,_,_ in "Only an estimate." }
        desk.check.analyze("Sam says Quillbird invoice export will ship Monday.",desk:desk,explicit:true)
        try await settle(desk.models.checkRun)
        XCTAssertEqual(desk.check.scope,prior.project)
        XCTAssertTrue(desk.models.checkRun.requests.first?.contains("Friday") == true)
        XCTAssertFalse(desk.models.checkRun.requests.first?.contains("other.tsx") == true)
    }
    func testWithdrawBeforeSending() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:folder) }
        let store = HistoryStore(directory:folder,key:SymmetricKey(size:.bits256))
        let prior = Desk()
        prior.openHistory(store)
        prior.setLocalProject("Atlas")
        prior.hear("We agreed the invoice export ships Friday.",force:true,speaker:.others,voice:1)
        let desk = Desk()
        desk.openHistory(store)
        desk.setLocalProject("Atlas")
        desk.models.liveEnabled = true
        var prompts = [String]()
        desk.models.live.perform = { _,_,_,prompt in prompts.append(prompt); return "An earlier statement mentioned Friday [A]." }
        desk.hear("The invoice export ships Monday.")
        XCTAssertTrue(desk.livePreview.contains("Friday"))
        desk.deleteMeeting(prior.current.id)
        XCTAssertFalse(desk.livePreview.contains("Friday"))
        try await settle(desk.models.live)
        XCTAssertFalse(prompts.contains(where: { $0.contains("Friday") }))
        XCTAssertTrue(desk.models.live.answer.isEmpty)
    }
    func testNoClaimOnlyCitations() async throws {
        let desk = Desk()
        desk.check.preference = "-"
        desk.models.checkRun.perform = { _,_,_,preview in
            let transport = ModelReview { _ in
                (200,Data(#"{"stop_reason":"end_turn","content":[{"type":"text","text":"This is supported by evidence [A]."}]}"#.utf8))
            }
            return try await transport.review(provider:.anthropic,model:"test",apiKey:"fixture",preview:preview)
        }
        desk.check.analyze("[A] The invoice export is ready.",desk:desk,explicit:true)
        try await settle(desk.models.checkRun)
        XCTAssertTrue(desk.models.checkRun.answer.isEmpty)
    }
    func testNoPromptNumbers() async throws {
        let desk = Desk()
        desk.check.preference = "-"
        desk.models.checkRun.perform = { _,_,_,preview in
            let transport = ModelReview { _ in
                (200,Data(#"{"stop_reason":"end_turn","content":[{"type":"text","text":"It will take 85 days."}]}"#.utf8))
            }
            return try await transport.review(provider:.anthropic,model:"test",apiKey:"fixture",preview:preview)
        }
        desk.check.analyze("The invoice export is nearly ready.",desk:desk,explicit:true)
        try await settle(desk.models.checkRun)
        XCTAssertTrue(desk.models.checkRun.answer.isEmpty)
    }

    func testFailedReviewNeverSubstitutesLocalQuestion() async throws {
        let desk = desk(), run = desk.models.checkRun
        run.perform = { _,_,_,_ in throw CodexReview.Failure.unavailable }
        desk.check.analyze(claim,desk:desk,explicit:true)
        try await settle(run)
        XCTAssertTrue(run.error.contains("Codex"))
        XCTAssertTrue(run.answer.isEmpty)
        XCTAssertTrue(desk.check.question.isEmpty)
        XCTAssertFalse(desk.check.thinking)
    }

    func testNamedFamilyCanFindChangesWithoutJoiningPrivateHistory() async throws {
        let desk = desk(), run = desk.models.checkRun
        desk.repositories.append("other/iris-server")
        desk.updateCatalog([])
        var previous = Conversation()
        previous.project = "github:example/birch-web"
        previous.turns = [Turn("We agreed that booking updates ship Friday.",speaker:.others)]
        desk.records = [previous]
        desk.inspectWork = { [facts] _,_,scope,repos in
            XCTAssertNil(scope)
            XCTAssertEqual(repos,["example/birch-studio","example/birch-web"])
            return facts
        }
        run.perform = { [answer] _,_,_,prompt in
            XCTAssertFalse(prompt.contains("Friday"))
            return answer
        }
        desk.check.analyze("Morgan spent 4 hours on UI updates for Birch and says changes in apps should be that quick.",desk:desk,explicit:true)
        try await settle(run)
        XCTAssertNil(desk.check.scope)
        XCTAssertEqual(run.sources.count,3)
        XCTAssertEqual(run.answer,answer)

        desk.inspectWork = { _,_,_,_ in XCTFail("Mixed client lookup"); return [] }
        run.perform = { _,_,_,_ in "Which project is this for?" }
        desk.check.analyze("Morgan said Birch and Iris UI changes are easy.",desk:desk,explicit:true)
        try await settle(run)
        XCTAssertFalse(run.searchedWork)
    }

    func testFormattedJudgmentSurvivesAnOptionalQuestion() async throws {
        for speaker in [Speaker.typed, .others, .you] {
            let desk = desk()
            let check = speaker == .you
            desk.manual = true
            desk.models.liveEnabled = true
            let run = check ? desk.models.checkRun : desk.models.live
            run.perform = { _,_,_,_ in
                "The edit used a mock API [R1, R2].\n\nThe existing calendar may already support viewing.\n\nQuestion: What concrete test validates one changed field against the production save endpoint?"
            }
            if check { desk.check.analyze(claim,desk:desk,explicit:true) }
            else { desk.hear(claim,speaker:speaker) }
            try await settle(run)
            XCTAssertEqual(run.requests.count,1)
            XCTAssertEqual(run.recommendation,"The edit used a mock API [R1] [R2]. The existing calendar may already support viewing.")
            XCTAssertNil(run.question)
            XCTAssertEqual(run.error,"")
        }
    }

    func testTrailingCitationAndWrappedQuestionKeepTheirBoundaries() throws {
        let question = "Does the live route support updates from a customer?"
        let wrapped = question.replacingOccurrences(of:"support updates",with:"support\nupdates")
        for judgment in ["This is a mock API. [R1]", "This is a mock API [R1].",
                         "This was a prototype. The server may differ [R1]"] {
            for split in [" ", "\n", "\nQuestion: "] {
                let result = try ModelReview.assessment(judgment + split + wrapped,citations:[],work:["[R1]"])
                XCTAssertEqual(result,judgment + "\n" + question)
            }
        }
        XCTAssertEqual(try ModelReview.assessment("Mock data [R1]. Does the\nAPI exist yet?",citations:[],work:["[R1]"]),"Mock data [R1].\nDoes the API exist yet?")
        for question in ["Which screens work today?", "Do you mean e.g. signed-in accounts?"] {
            let judgment = "This was a prototype. The server may differ [R1]"
            XCTAssertEqual(try ModelReview.assessment(judgment + "\n" + question,citations:[],work:["[R1]"]),judgment + "\n" + question)
        }
        XCTAssertThrowsError(try ModelReview.assessment("This is a mock API. [R9] " + question,citations:[],work:["[R1]"]))
    }

    func testSingleLineQuestionAndSearchFailureAreDistinguishable() async throws {
        let desk = desk(), run = desk.models.checkRun
        run.perform = { _,_,_,_ in "The change only exercises the demo [R1]. Does the app already return these records?" }
        desk.check.analyze(claim,desk:desk,explicit:true)
        try await settle(run)
        XCTAssertEqual(run.question,"Does the app already return these records?")
        XCTAssertEqual(run.recommendation,"The change only exercises the demo [R1].")
        for (response,fragment) in [("LOOKUP billing","search"),("Only a lead [R99].","source"),
                                    ("What else should we ask?","assessment"),("The edit is safe.","citation")] {
            run.perform = { _,_,_,_ in response }
            desk.check.analyze(claim,desk:desk,explicit:true)
            try await settle(run)
            XCTAssertTrue(run.answer.isEmpty)
            XCTAssertTrue(run.error.localizedCaseInsensitiveContains(fragment),run.error)
            XCTAssertFalse(run.error.contains("model ID"))
        }
    }

    func testLiveSpeakingLineAndReplyThroughResolution() async throws {
        let statement = "The prototype used sample data. I wouldn't use that estimate for a real booking."
        let question = "Can customers already change a booking with their own account?"
        for speaker in [Speaker.typed, .others] {
            let desk = desk(), run = desk.models.live
            desk.manual = speaker == .typed
            desk.models.liveEnabled = true
            var prompts: [String] = []
            run.perform = { _,_,_,prompt in
                prompts.append(prompt)
                switch prompts.count {
                case 1:
                    XCTAssertTrue(prompt.contains("square brackets"))
                    XCTAssertTrue(prompt.contains("revision IDs"))
                    return "SAY: \(statement)\nThe prototype used a fake route [R2]."
                case 2: return "ASK: \(question)\nThe mock route [R2] cannot establish customer access."
                default: return "PASS"
                }
            }
            desk.hear(claim,speaker:speaker)
            try await settle(run)
            XCTAssertEqual(desk.wording,statement)
            XCTAssertEqual(run.recommendation,"The prototype used a fake route [R2].")
            XCTAssertNil(run.question)
            if speaker == .typed { desk.asked() }
            else { desk.hear(statement,speaker:.you) }
            XCTAssertEqual(desk.meeting.exchange?.question,statement)
            XCTAssertTrue(desk.wording.isEmpty)
            desk.hear("We already have a service to save edits.",speaker:speaker)
            try await settle(run)
            XCTAssertEqual(run.question,question)
            XCTAssertEqual(desk.wording,question)
            XCTAssertTrue(prompts.last?.contains("Statement: " + statement) == true)
            desk.asked()
            desk.hear("Yes, customers can edit their own bookings. Only layout is in scope.",speaker:speaker)
            try await settle(run)
            XCTAssertEqual(prompts.count,3)
            for text in [claim,statement,"service to save edits",question,"Only layout"] {
                XCTAssertTrue(prompts.last?.contains(text) == true)
            }
            XCTAssertTrue(desk.wording.isEmpty)
            XCTAssertTrue(run.quiet)
            XCTAssertFalse(desk.hasLiveSuggestion)
            XCTAssertTrue(run.answer.isEmpty)
            XCTAssertTrue(run.error.isEmpty)
            XCTAssertTrue(desk.records.isEmpty)
        }
    }

    func testLiveCorrectingTheStatementTriggersAnotherReview() async throws {
        for speaker in [Speaker.typed, .others] {
            let desk = desk(), run = desk.models.live
            desk.manual = speaker == .typed
            desk.models.liveEnabled = true
            var calls = 0
            let correction = "The prototype did save bookings."
            run.perform = { _,_,_,prompt in
                calls += 1
                if calls == 1 { return "SAY: The prototype did not save bookings.\nThe mock endpoint was read-only [R2]." }
                XCTAssertTrue(prompt.contains(correction))
                return "PASS"
            }
            desk.hear(claim,speaker:speaker)
            try await settle(run)
            XCTAssertEqual(desk.wording,"The prototype did not save bookings.")
            desk.hear(correction,speaker:speaker)
            try await settle(run)
            XCTAssertEqual(calls,2)
            XCTAssertTrue(run.quiet)
        }
    }

    func testLiveCancelsPendingSpeechAndKeepsUnspokenAdviceOutOfReplies() async throws {
        let desk = desk(), run = desk.models.live
        desk.manual = true
        desk.models.liveEnabled = true
        var prompts = [String]()
        let line = "The schedule currently reads sample bookings."
        run.perform = { _,_,_,prompt in
            prompts.append(prompt)
            return "SAY: " + line + "\nThe prototype uses sample data [R2]."
        }
        desk.hear(claim)
        try await settle(run)
        XCTAssertTrue(desk.hasLiveSuggestion)
        desk.hear("I did this on the prototype.")
        XCTAssertFalse(desk.hasLiveSuggestion)
        try await settle(run)
        XCTAssertFalse(try XCTUnwrap(prompts.last).contains(line))
        desk.models.liveEnabled = false
        XCTAssertTrue(run.answer.isEmpty)
        XCTAssertNil(run.spokenLine)
        XCTAssertFalse(desk.hasLiveSuggestion)
    }

    func testLiveDoesNotWaitForStalledGitOrPublishLateSources() async throws {
        let desk = desk(), run = desk.models.live
        var release: CheckedContinuation<Void,Never>?
        desk.inspectWork = { [facts] _,_,_,_ in
            await withCheckedContinuation { release = $0 }
            return facts
        }
        desk.manual = true
        desk.models.liveEnabled = true
        desk.manualSources = [("Guide","Edits in the demo only update sample bookings.")]
        let question = "Does the live app save booking changes?"
        run.perform = { _,_,_,prompt in
            XCTAssertTrue(prompt.contains("SAY:"))
            XCTAssertFalse(prompt.hasPrefix(ReviewSearch.offer))
            return "ASK: \(question)\nA prototype alone cannot establish that."
        }
        let start = ContinuousClock.now
        desk.hear(claim)
        try await settle(run)
        XCTAssertNotNil(release)
        XCTAssertEqual(desk.wording,question)
        XCTAssertLessThan(start.duration(to:.now),.milliseconds(1900))
        release?.resume()
        try await Task.sleep(for:.milliseconds(60))
        XCTAssertTrue(run.sources.isEmpty)
        XCTAssertEqual(run.requests.count,1)
        XCTAssertEqual(desk.wording,question)
        desk.reset()
        XCTAssertTrue(run.answer.isEmpty)
    }

    private let generalization = "Morgan said that he only spent a few hours making UI updates, hence UI updates for any app should be extremely easy."

    func testLiveTimeToProviderAndGroundedExample() async throws {
        for speaker in [Speaker.typed,.others] {
            for provider in [ModelReview.Provider.codex,.openAI,.anthropic,.apple] {
                let desk = desk(), run = desk.models.live
                desk.models.provider = provider
                if provider == .openAI || provider == .anthropic { desk.models.key = "fixture" }
                desk.models.automaticLive = true
                if speaker == .typed { desk.manual = true } else { desk.routeAudio(.system) }
                var calls = 0
                let line = "The demo can show sample bookings, but saving a real booking may require server changes."
                let start = ContinuousClock.now
                run.perform = { selected,_,_,prompt in
                    calls += 1
                    XCTAssertLessThan(start.duration(to:.now),.milliseconds(160))
                    XCTAssertEqual(selected,provider)
                    XCTAssertTrue(prompt.contains("specific example"))
                    XCTAssertTrue(prompt.contains("conditional"))
                    XCTAssertTrue(prompt.contains("[R2]"))
                    XCTAssertTrue(run.earlyEvidence?.contains("fake route") == true)
                    return "SAY: " + line + "\nThe schedule uses a fake route [R2]."
                }
                desk.hear(generalization,speaker:speaker)
                try await settle(run)
                XCTAssertEqual(calls,1)
                XCTAssertNil(run.earlyEvidence)
                XCTAssertEqual(desk.wording,line)
                XCTAssertTrue(run.recommendation.contains("[R2]"))
            }
        }
    }

    func testLiveConditionalExampleWithoutGit() async throws {
        let desk = desk(), run = desk.models.live
        desk.manual = true
        desk.holdContext = true
        desk.models.liveEnabled = true
        let start = ContinuousClock.now
        let line = "If the form saves a new address, even a small field may need server changes."
        run.perform = { _,_,_,prompt in
            XCTAssertLessThan(start.duration(to:.now),.milliseconds(160))
            XCTAssertFalse(prompt.contains("[R1]"))
            XCTAssertTrue(prompt.contains("conditional"))
            return "SAY: " + line + "\nThe reported time only covers the original edits."
        }
        desk.hear(generalization)
        try await settle(run)
        XCTAssertEqual(desk.wording,line)
        XCTAssertEqual(run.requests.count,1)
    }

    func testEarlyEvidenceIsAFilteredRecordOnlyWhileWaiting() async throws {
        let desk = desk(), run = desk.models.live
        desk.inspectWork = { _,_,_,_ in [
            ("Git birch @ abc1234","Sample UI edit."),
            ("API birch @ abc1234","UI references api/booking.ts. Header mentions mock API data. Runtime unverified.")
        ] }
        desk.manual = true
        desk.models.liveEnabled = true
        var release: CheckedContinuation<Void,Never>?
        run.perform = { _,_,_,_ in
            await withCheckedContinuation { release = $0 }
            return "SAY: This must never arrive after pause.\nThe demo uses mock data [R2]."
        }
        desk.hear(generalization)
        for _ in 0..<100 where release == nil { try await Task.sleep(for:.milliseconds(10)) }
        XCTAssertNotNil(release)
        XCTAssertEqual(run.earlyEvidence,"[R2] API birch @ abc1234 · Header mentions mock API data. Runtime unverified.")
        XCTAssertNil(run.firstLineMS)
        XCTAssertTrue(desk.wording.isEmpty)
        desk.models.liveEnabled = false
        release?.resume()
        await Task.yield()
        XCTAssertTrue(desk.wording.isEmpty)
        XCTAssertNil(run.firstLineMS)
        XCTAssertNil(run.earlyEvidence)
        XCTAssertTrue(run.sources.isEmpty)
    }

    func testWithdrawWhileWaitingForFolderDoesNotInspectOrSend() async throws {
        let desk = desk()
        var release: CheckedContinuation<Bool,Never>?
        desk.probeFolder = { _ in await withCheckedContinuation { release = $0 } }
        desk.inspectWork = { _,_,_,_ in XCTFail("Scope withdrawn"); return [] }
        desk.models.live.perform = { _,_,_,_ in XCTFail("Consent withdrawn"); return "PASS" }
        desk.models.automaticLive = true
        desk.manual = true
        desk.hear(generalization)
        for _ in 0..<50 where release == nil { try await Task.sleep(for:.milliseconds(1)) }
        XCTAssertNotNil(release)
        desk.models.liveEnabled = false
        release?.resume(returning:true)
        try await Task.sleep(for:.milliseconds(100))
        XCTAssertEqual(desk.folderAccess,.idle)
        XCTAssertTrue(desk.models.live.requests.isEmpty)
    }

    func testOldFolderDecisionCannotCrossIntoAnotherMeeting() async throws {
        let desk = desk()
        var release: CheckedContinuation<Bool,Never>?
        desk.probeFolder = { _ in await withCheckedContinuation { release = $0 } }
        desk.models.automaticLive = true
        desk.manual = true
        for _ in 0..<50 where release == nil { try await Task.sleep(for:.milliseconds(5)) }
        XCTAssertNotNil(release)
        desk.reset()
        desk.probeFolder = { _ in false }
        desk.manual = true
        for _ in 0..<50 where desk.folderAccess == .checking { try await Task.sleep(for:.milliseconds(5)) }
        release?.resume(returning:true)
        await Task.yield()
        XCTAssertEqual(desk.folderAccess,.unavailable)
    }

    func testPendingFolderDoesNotBlockOrAutomaticallyResend() async throws {
        for typed in [true,false] {
            let desk = desk(), run = desk.models.live
            var resume: CheckedContinuation<Bool,Never>?
            var probes = 0, calls = 0
            desk.probeFolder = { _ in
                probes += 1
                return await withCheckedContinuation { resume = $0 }
            }
            desk.models.automaticLive = true
            if typed { desk.manual = true } else { desk.routeAudio(.system) }
            for _ in 0..<50 where resume == nil { try await Task.sleep(for:.milliseconds(5)) }
            XCTAssertEqual(probes,1)
            let start = ContinuousClock.now
            run.perform = { _,_,_,prompt in
                calls += 1
                if calls == 1 { XCTAssertLessThan(start.duration(to:.now),.milliseconds(300)) }
                XCTAssertEqual(prompt.contains("[R2]"),calls == 2)
                return "PASS"
            }
            desk.hear(generalization,speaker:typed ? .typed : .others)
            try await settle(run)
            XCTAssertTrue(run.canRetryWork)
            XCTAssertTrue(run.limitation?.contains("folder access") == true)
            XCTAssertNil(run.earlyEvidence)
            resume?.resume(returning:true)
            try await Task.sleep(for:.milliseconds(30))
            XCTAssertEqual(calls,1)
            XCTAssertTrue(run.sources.isEmpty)
            desk.reviewLastTurn()
            try await settle(run)
            XCTAssertEqual(calls,2)
            XCTAssertEqual(probes,1)
            XCTAssertEqual(run.sources.count,facts.count)
        }
    }

    func testChosenProjectStillChecksAccessButAnEmptySearchDoesNotInviteRetry() async throws {
        let desk = desk(), run = desk.models.live
        var probes = 0
        desk.project = "birch-studio"
        desk.current.project = MeetingContext.scope(desk.project,projects:desk.projects,repositories:desk.repositories)
        desk.holdContext = true
        desk.probeFolder = { _ in probes += 1; return true }
        desk.inspectWork = { _,_,_,_ in [] }
        desk.manual = true
        desk.models.liveEnabled = true
        run.perform = { _,_,_,_ in "PASS" }
        desk.hear(generalization)
        try await settle(run)
        XCTAssertEqual(probes,1)
        XCTAssertNotNil(run.limitation)
        XCTAssertFalse(run.canRetryWork)
    }

    func testReconnectingGitKeepsTheTurnAndWaitsForExplicitReview() async throws {
        let desk = desk(), run = desk.models.live
        let original = try XCTUnwrap(desk.workRoot)
        var calls = 0
        desk.probeFolder = { _ in false }
        run.perform = { _,_,_,_ in calls += 1; return "PASS" }
        desk.manual = true
        desk.models.liveEnabled = true
        desk.hear(generalization,speaker:.typed)
        try await settle(run)
        let turn = try XCTUnwrap(desk.meeting.turns.last)
        XCTAssertEqual(desk.folderAccess,.unavailable)
        XCTAssertTrue(run.sources.isEmpty)
        XCTAssertTrue(run.limitation?.contains("Reconnect") == true)
        desk.chooseWorkRoot { current in XCTAssertEqual(current,original); return nil }
        XCTAssertEqual(desk.workRoot,original)
        XCTAssertTrue(desk.models.liveEnabled)
        desk.probeFolder = { $0 == original }
        desk.chooseWorkRoot { $0 }
        XCTAssertFalse(desk.models.liveEnabled)
        XCTAssertEqual(desk.folderAccess,.idle)
        XCTAssertEqual(calls,1)
        desk.reviewLastTurn()
        try await settle(run)
        XCTAssertEqual(calls,2)
        XCTAssertEqual(run.sources.count,facts.count)
        XCTAssertEqual(desk.meeting.turns.map(\.id),[turn.id])
        XCTAssertNil(desk.project)
    }

    func testFolderProbeFollowsConsentAndScope() async throws {
        let desk = desk(), run = desk.models.live
        var probes = 0
        desk.probeFolder = { _ in probes += 1; return false }
        desk.manual = true
        try await Task.sleep(for:.milliseconds(10))
        XCTAssertEqual(probes,0)
        desk.models.liveEnabled = true
        run.perform = { _,_,_,_ in "PASS" }
        desk.hear(generalization)
        try await settle(run)
        XCTAssertTrue(run.sources.isEmpty)
        XCTAssertTrue(run.limitation?.contains("unavailable") == true)
        XCTAssertEqual(probes,1)
        desk.probeFolder = { _ in probes += 1; return true }
        desk.reviewLastTurn()
        try await settle(run)
        XCTAssertEqual(probes,2)
        XCTAssertEqual(run.sources.count,facts.count)
        desk.workRoot = URL(fileURLWithPath:"/other")
        XCTAssertFalse(desk.models.liveEnabled)
        XCTAssertTrue(run.sources.isEmpty)
        desk.holdContext = true
        desk.models.liveEnabled = true
        desk.hear(generalization)
        try await settle(run)
        XCTAssertEqual(probes,2)
    }

    func testOffDoesNotCoachOrSaveInventedQuestions() async throws {
        let desk = desk()
        desk.manual = true
        desk.retaining = true
        desk.draft = generalization
        desk.submit()
        XCTAssertEqual(desk.meeting.turns.last?.text,generalization)
        XCTAssertFalse(desk.hasLiveSuggestion)
        XCTAssertEqual(desk.wording,"")
        XCTAssertTrue(desk.current.questions.isEmpty)
        XCTAssertTrue(desk.current.challenges?.isEmpty ?? true)
        XCTAssertTrue(desk.models.live.requests.isEmpty)
    }

    func testLiveRejectsGenericDelegationWithoutRetry() async throws {
        for line in ["What would we need to change in this app?", "Can you pick one example and show what you expected to happen instead?"] {
            let desk = desk(), run = desk.models.live
            desk.manual = true
            desk.holdContext = true
            desk.models.liveEnabled = true
            run.perform = { _,_,_,prompt in
                XCTAssertFalse(prompt.contains("For a prototype estimate"))
                return "SAY: Morgan's updates took a few hours. " + line + "\nThere is only one example."
            }
            desk.hear(generalization)
            try await settle(run)
            XCTAssertEqual(run.requests.count,1)
            XCTAssertTrue(desk.wording.isEmpty)
            XCTAssertFalse(run.error.isEmpty)
        }
    }

    func testReviewLatestPreservesPairsAndWithdrawsSources() async throws {
        let desk = desk(), run = desk.models.live
        desk.manual = true
        desk.draft = generalization
        desk.submit()
        let first = try XCTUnwrap(desk.meeting.turns.last?.id)
        let point = "Moving a field is different from saving it against a real booking."
        let question = "Can signed-in customers save the new field?"
        var prompts: [String] = []
        run.perform = { _,_,_,prompt in
            prompts.append(prompt)
            return prompts.count == 1 ? "SAY: \(point)\nThe schedule uses a fake route [R2]." :
                "ASK: \(question)\nThe prototype uses simulated data [R2]."
        }
        XCTAssertNil(run.advice(for:first))
        desk.reviewLastTurn()
        try await settle(run)
        XCTAssertEqual(run.turnID,first)
        XCTAssertEqual(run.advice(for:first)?.line,point)
        XCTAssertTrue(run.evidence.contains { $0.contains("fake route") })
        desk.asked()
        desk.hear("He said he did this in the prototype environment.")
        try await settle(run)
        let second = try XCTUnwrap(desk.meeting.turns.last?.id)
        XCTAssertEqual(run.turnID,second)
        XCTAssertEqual(run.advice(for:second)?.line,question)
        XCTAssertTrue(run.advice(for:first)?.raised == true)
        XCTAssertEqual(run.advice(for:first)?.line,point)
        XCTAssertEqual(run.advice(for:first)?.evidence.count,3)
        XCTAssertEqual(prompts.count,2)
        for part in [generalization,point,"prototype environment"] {
            XCTAssertTrue(prompts.last?.contains(part) == true)
        }
        desk.clearSources()
        XCTAssertTrue(run.history.isEmpty)
        XCTAssertNil(run.advice(for:second))
        XCTAssertTrue(run.evidence.isEmpty)
        XCTAssertEqual(desk.meeting.turns.count,2)
    }

    func testUnmarkedClarificationKeepsOriginalAndSettledTurn() async throws {
        let desk = desk(), run = desk.models.live
        desk.manual = true
        desk.models.liveEnabled = true
        var prompts: [String] = []
        run.perform = { _,_,_,prompt in
            prompts.append(prompt)
            return prompts.count == 1 ? "SAY: Saving a real booking could require new permissions.\nThe sample uses a fake route [R2]." : "PASS"
        }
        desk.hear(generalization)
        try await settle(run)
        let first = try XCTUnwrap(run.turnID)
        desk.hear("I did it in the prototype environment, and the real app is layout only.")
        try await settle(run)
        XCTAssertTrue(prompts.last?.contains(generalization) == true)
        XCTAssertFalse(prompts.last?.contains("could require new permissions") == true)
        XCTAssertTrue(run.quiet)
        XCTAssertEqual(run.turnID,desk.meeting.turns.last?.id)
        XCTAssertFalse(try XCTUnwrap(run.advice(for:first)).raised)
        desk.models.liveEnabled = false
        XCTAssertTrue(run.history.isEmpty)
        XCTAssertNil(run.turnID)
        XCTAssertTrue(run.requests.isEmpty)
    }

    func testLocalLiveWorkWhenRequested() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["CHECK_CONNECTIONS"] == "1", let path = env["CHECK_WORK_ROOT"], let text = env["CHECK_WORK_CLAIM"],
              let catalog = env["CHECK_WORK_REPOS"] else { return }
        let desk = Desk(), run = desk.models.live
        desk.manual = true
        desk.retaining = false
        desk.workRoot = URL(fileURLWithPath:path)
        desk.repositories = catalog.components(separatedBy:",")
        desk.updateCatalog([])
        desk.models.liveEnabled = true
        let signals = (env["CHECK_WORK_TERMS"] ?? "").split(separator:",")
        var ready = false
        let start = ContinuousClock.now
        run.perform = { _,_,_,prompt in
            let matches = signals.filter { prompt.contains($0) }.count
            print("Live provider input",start.duration(to:.now),"records",run.sources.count,"matched",matches,"of",signals.count)
            ready = !run.sources.isEmpty && matches == signals.count
            return "PASS"
        }
        desk.hear(text)
        try await settle(run)
        XCTAssertTrue(ready)
        XCTAssertTrue(desk.records.isEmpty)
    }

    func testSignedInTransferWhenRequested() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["CHECK_TRANSFER"] == "1", env["CI"] == nil else { return }
        for withEvidence in [false,true] {
            let desk = desk(), run = desk.models.live
            desk.manual = true
            desk.holdContext = !withEvidence
            desk.models.liveEnabled = true
            let start = ContinuousClock.now
            desk.hear(generalization)
            for _ in 0..<600 where run.busy { try await Task.sleep(for:.milliseconds(100)) }
            print("Synthetic transfer",start.duration(to:.now),run.requests.count,run.sources.count,run.error,desk.wording,run.recommendation)
            XCTAssertFalse(desk.wording.isEmpty)
            XCTAssertEqual(run.requests.count,1)
            XCTAssertEqual(run.sources.count,withEvidence ? facts.count : 0)
            if withEvidence { XCTAssertTrue(run.recommendation.contains("[R2]")) }
            XCTAssertTrue(desk.records.isEmpty)
        }
    }

    func testWithdrawDoesNotReuseHiddenAdvice() async throws {
        for action in ["clear","disable","change provider"] {
            let desk = desk(), run = desk.models.live
            desk.holdContext = true
            let point = "The schedule currently reads the hidden Marigold service."
            var prompts: [String] = []
            run.perform = { _,_,_,prompt in
                prompts.append(prompt)
                return prompts.count == 1 ? "SAY: " + point + "\nThe prototype uses sample data." : "PASS"
            }
            desk.models.liveEnabled = true
            desk.hear(claim)
            try await settle(run)
            XCTAssertEqual(desk.wording,point)
            desk.asked()
            switch action {
                case "clear": desk.clearSources()
                case "disable": desk.models.liveEnabled = false
                default: desk.models.provider = .apple
            }
            XCTAssertTrue(run.history.isEmpty)
            XCTAssertTrue(run.requests.isEmpty)
            XCTAssertFalse(desk.livePreview.contains(point),action)
            desk.models.liveEnabled = true
            desk.hear("We already have a service to save edits.")
            try await settle(run)
            XCTAssertEqual(prompts.count,2)
            XCTAssertFalse(try XCTUnwrap(prompts.last).contains(point),action)
        }
    }

    func testOffFollowupDoesNotInventAskedQuestion() async throws {
        let desk = desk(), run = desk.models.live
        desk.holdContext = true
        run.perform = { _,_,_,_ in "PASS" }
        desk.hear(claim)
        let cached = try XCTUnwrap(desk.meeting.cue?.question)
        desk.hear("I did this in the prototype environment.")
        desk.reviewLastTurn()
        try await settle(run)
        XCTAssertFalse(try XCTUnwrap(run.requests.last).contains(cached),cached)
    }

    func testPreviewLatestTurn() async throws {
        let desk = desk()
        desk.models.search = .preview
        desk.hear(claim)
        desk.hear("Zebra")
        XCTAssertTrue(desk.livePreview.isEmpty || desk.livePreview.contains("Zebra"))
    }

    func testProjectAndExternalChangesInLiveAndCheck() async throws {
        for live in [true,false] {
            for outside in [true,false] {
                let desk = desk(), settings = desk.models
                desk.manual = true
                let run = live ? settings.live : settings.checkRun
                let text = "I changed the booking refund approval flow" + (outside ? " on their end." : ".")
                let label = "Git birch-web @ abcdefaa"
                var inspected = 0
                desk.inspectWork = { _,_,_,_ in
                    inspected += 1
                    return [(label,"Matching path bookings/refundApproval.ts. Authorship unverified.")]
                }
                desk.manualSources = [("Restricted","Internal project excerpt")]
                run.perform = { _,_,_,prompt in
                    XCTAssertEqual(prompt.contains(label),!outside)
                    XCTAssertFalse(prompt.contains("Internal project excerpt"))
                    XCTAssertEqual(prompt.contains("LOOKUP"),live && !outside)
                    return (live ? "SAY: The rollout still depends on who can authorize refunds.\n" : "") +
                        (outside ? "Their deployment process is unknown." : "A file matches the topic, but authorship is unknown [R1].")
                }
                if live {
                    settings.liveEnabled = true
                    desk.hear(text)
                } else { desk.check.analyze(text,desk:desk,explicit:true) }
                try await settle(run)
                XCTAssertEqual(inspected,outside ? 0 : 1)
                XCTAssertEqual(run.sources.count,outside ? 0 : 1)
                XCTAssertTrue(run.error.isEmpty,run.error)
                XCTAssertFalse(run.answer.isEmpty)
                XCTAssertNil(desk.current.project)
            }
        }
    }

    func testPauseBeforeFirstAudio() async throws {
        let desk = Desk()
        desk.retaining = false
        desk.models.automaticLive = true
        desk.client = "Zoom"
        XCTAssertFalse(desk.idle)
        var calls = 0
        desk.models.live.perform = { _,_,_,_ in calls += 1; return "PASS" }
        desk.models.liveEnabled = true
        desk.models.liveEnabled = false
        desk.routeAudio(.both)
        desk.audio.onTurn?(.system,"UI edits in one app prove all other apps should be simple.",nil)
        for _ in 0..<100 where desk.models.live.busy { try await Task.sleep(for:.milliseconds(10)) }
        XCTAssertFalse(desk.models.liveEnabled)
        XCTAssertEqual(calls,0)
    }

    private func settle(_ desk: Desk) async throws {
        for _ in 0..<250 where desk.models.live.busy || desk.indexing { try await Task.sleep(for:.milliseconds(10)) }
        XCTAssertFalse(desk.models.live.busy)
    }
    private func deskWithProjectNote() -> Desk {
        let desk = Desk()
        desk.retaining = false
        desk.workRoot = URL(fileURLWithPath:"/fictional")
        desk.inspectWork = { _,_,_,_ in [("Git Marigold","booking/approval.ts")] }
        desk.manualSources = [("Notes","Marigold handles booking refund approval.")]
        desk.rebuild()
        desk.models.automaticLive = true
        desk.manual = true
        desk.models.live.perform = { _,_,_,_ in "PASS" }
        return desk
    }
    func testConversationOnlyWithEarlierNote() async throws {
        let desk = deskWithProjectNote()
        try await settle(desk)
        desk.selectProject(nil)
        try await settle(desk)
        desk.hear("The booking refund approval workflow took just a few hours.")
        try await settle(desk)
        let prompt = try XCTUnwrap(desk.models.live.requests.last)
        XCTAssertFalse(prompt.contains("Marigold handles booking refund approval."))
        XCTAssertFalse(prompt.contains("LOOKUP"))
        desk.startReplay("Review booking refund approval.")
        XCTAssertTrue(desk.manualSources.isEmpty)
    }

    func testExplicitExternalStatementAcrossTurns() async throws {
        let desk = deskWithProjectNote()
        try await settle(desk)
        desk.hear("We are talking about the booking refund approval changes on their end.")
        try await settle(desk)
        XCTAssertTrue(desk.models.live.evidence.isEmpty)
        desk.hear("The team walked through the entire process.")
        try await settle(desk)
        desk.hear("There were several people at the walkthrough.")
        try await settle(desk)
        desk.hear("The booking refund approval workflow took just a few hours.")
        try await settle(desk)
        let prompt = try XCTUnwrap(desk.models.live.requests.last)
        XCTAssertTrue(prompt.contains("The change was reported on another system."))
        XCTAssertFalse(prompt.contains("Marigold"))
        XCTAssertFalse(prompt.contains("LOOKUP"))
        desk.hear("Why?")
        try await settle(desk)
        let follow = try XCTUnwrap(desk.models.live.requests.last)
        XCTAssertFalse(follow.contains("Marigold"))
        XCTAssertFalse(follow.contains("LOOKUP"))
        XCTAssertTrue(follow.contains("The change was reported on another system."))
    }

    func testAutomaticProviderOnNewTypedAndAudioSessions() async throws {
        for provider in ModelReview.Provider.allCases {
            let suite = UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName:suite))
            defer { defaults.removePersistentDomain(forName:suite) }
            let initial = ReviewSettings(defaults:defaults)
            initial.provider = provider
            XCTAssertFalse(initial.automaticLive)
            initial.automaticLive = true
            let desk = Desk(defaults:defaults), settings = desk.models
            XCTAssertTrue(settings.automaticLive)
            if provider == .openAI || provider == .anthropic {
                XCTAssertFalse(settings.canAdvise)
                settings.key = "fixture-test-key"
            }
            var calls: [ModelReview.Provider] = []
            settings.live.perform = { selected,_,_,_ in
                calls.append(selected)
                return "PASS"
            }
            desk.retaining = false
            desk.manual = true
            XCTAssertTrue(settings.liveEnabled)
            desk.hear(generalization)
            try await settle(settings.live)
            XCTAssertEqual(calls,[provider])
            settings.liveEnabled = false
            desk.routeAudio(.both)
            XCTAssertFalse(settings.liveEnabled)
            desk.reset()
            desk.retaining = false
            desk.routeAudio(.both)
            desk.audio.onTurn?(.system,generalization,nil)
            try await settle(settings.live)
            XCTAssertEqual(calls,[provider,provider])
            desk.reset(sample:true)
            XCTAssertFalse(settings.liveEnabled)
            desk.reset()
            desk.startReplay("First fictional claim should be quick.")
            XCTAssertFalse(settings.liveEnabled)
            desk.reset()
            settings.provider = provider == .codex ? .anthropic : .codex
            XCTAssertFalse(settings.automaticLive)
            settings.provider = provider
            if provider != .apple {
                settings.search = .preview
                desk.manual = true
                XCTAssertFalse(settings.liveEnabled)
            }
            settings.automaticLive = false
            XCTAssertFalse(ReviewSettings(defaults:defaults).automaticLive)
        }
    }

    func testSignedInClarificationWhenRequested() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["CHECK_TRANSFER"] == "1", env["CI"] == nil else { return }
        let desk = desk(), run = desk.models.live
        desk.manual = true
        desk.holdContext = true
        desk.models.liveEnabled = true
        let provider = run.perform
        run.perform = { _,_,_,_ in
            "SAY: Hiding a field can be simple, while adding a similar field may require the server to save it.\nThe timing covers only the original edits."
        }
        desk.hear(generalization)
        try await settle(run)
        desk.asked()
        run.perform = provider
        desk.hear("Morgan replied, I did this in the prototype environment with mocked data and a role switcher.")
        for _ in 0..<300 where run.busy { try await Task.sleep(for:.milliseconds(100)) }
        print("Synthetic clarification",run.error,desk.wording,run.recommendation)
        XCTAssertEqual(run.requests.count,1)
        XCTAssertFalse(desk.wording.isEmpty)
        XCTAssertFalse(desk.wording.contains("prototype shows a field can be hidden"))
        XCTAssertTrue(desk.records.isEmpty)
    }

    private let setupClaim = "We set up the last event in an afternoon, so we can promise that for every event."
    private let setupEvidence = [("Event log","Last time the team moved a single table in an otherwise furnished room. No duration recorded.")]

    // Test-only anchors for these fixtures. A good explanation cannot rescue a vague opening.
    private func setupGrade(_ run: ReviewRun) -> String {
        guard run.recommendation.contains("[R1]") else { return "uncited" }
        let line = run.spokenLine?.lowercased() ?? ""
        if line.contains("permit") || line.contains("will take longer") { return "unsupported" }
        // Distinguish the recorded action from a concrete contrast based on the room's prior state.
        let furnished = line.contains("furnished") || line.contains("already had furniture")
        let contrast = ["seating","chairs","empty room","bring furniture"].contains(where:line.contains)
        guard line.contains(#/\btables?\b/#) || (furnished && contrast) else { return "vague" }
        return ["room","venue","setup","set up","furnish","event","space","hall","starting from scratch"]
            .contains(where:line.contains) ? "specific" : "missing comparison"
    }

    func testSpecificOpeningCannotBorrowItsExampleOrClock() async throws {
        for speaker in [Speaker.typed,.you,.others] {
            let desk = desk(), run = desk.models.live
            desk.inspectWork = { [setupEvidence] _,_,_,_ in setupEvidence }
            desk.manual = true
            desk.models.liveEnabled = true
            for (line,grade) in [
                ("A quick setup doesn't make every event easy to set up.","vague"),
                ("That estimate only covers comparable work.","vague"),
                ("We can promise an afternoon if we can fit everything in.","vague"),
                ("Moving a table in that room requires a permit.","unsupported"),
                ("The last room was furnished, so be careful.","vague"),
                ("We can promise every event an afternoon if seating works out.","vague"),
                ("The last room was furnished, but this crew might need to arrange seating.","specific"),
                ("Moving one table tells us little about furnishing an empty room.","specific")
            ] {
                run.perform = { _,_,_,prompt in
                    XCTAssertNil(run.firstLineMS)
                    XCTAssertNotNil(run.earlyEvidence)
                    XCTAssertTrue(prompt.components(separatedBy:"otherwise furnished room.").last?.contains("actual action") == true)
                    return "SAY: \(line)\nThe last job was a single table move [R1]."
                }
                desk.hear(setupClaim,speaker:speaker)
                try await settle(run)
                XCTAssertEqual(run.spokenLine,line)
                XCTAssertNotNil(run.firstLineMS)
                XCTAssertEqual(setupGrade(run),grade)
                XCTAssertEqual(run.requests.count,1)
            }
        }
    }

    // Opt-in semantic check. No project, actual meeting or microphone input.
    func testSignedInSummaryBeforeExampleWhenRequested() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["CHECK_SYNTHETIC_CUE"] == "scope", env["CI"] == nil else { return }
        let desk = desk(), run = desk.models.live
        desk.manual = true
        desk.models.liveEnabled = true
        defer { desk.models.endMeeting() }
        let source = "Git birch-web @ abcdef12"
        let provider = run.perform
        run.perform = { model,id,key,prompt in
            let result = try await provider(model,id,key,prompt)
            print("Synthetic response lengths",result.split(whereSeparator:\.isNewline).map(\.count))
            return result
        }
        for covered in [false,true] {
            let id = UUID()
            let statement = covered
                ? "The live service already checks permissions and returns every seat count we need. We are just renaming one heading and have time to test it."
                : "Their screen edits took a morning, so I think we can promise every venue the same turnaround for the finished product."
            let rule = covered ? "The existing service already checks signed-in permissions." :
                "The prototype simulates roles with a Preview switch. The real app checks signed-in permissions."
            let plan = covered ? "The existing service already supplies the required counts. No contract change." :
                "The backend plan calls for a new endpoint for venue counts. Who can see all venues is undecided. Deployment unknown."
            let preview = ModelReview.preview(claim:statement,evidence:[],live:true)
            run.advise(desk.models,preview:preview,material:ReviewMaterial(work:{
                var snapshot = WorkEvidence.Snapshot([(source,"Seat availability reuses the seat list."),
                    ("API birch-web @ abcdef12",rule)],investigate:{
                        [("Screen data birch-web @ abcdef12","Existing screen query links to GET demo/app/api/venues/report/route.ts. " + plan)]
                    })
                snapshot.changes[source] = self.screen
                if !covered { snapshot.controlSource = "API birch-web @ abcdef12" }
                return snapshot
            },turnID:id))
            for _ in 0..<3000 where run.busy { try await Task.sleep(for:.milliseconds(10)) }
            XCTAssertFalse(run.busy)
            XCTAssertTrue(run.error.isEmpty,run.error)
            XCTAssertEqual(run.requests.count,1)
            XCTAssertEqual(run.quiet,covered)
            XCTAssertTrue(desk.records.isEmpty)
            if covered { continue }
            let advice = try XCTUnwrap(run.advice(for:id))
            let line = try XCTUnwrap(advice.line).lowercased()
            let detail = try XCTUnwrap(advice.spokenExample)
            print("Fictional scope",run.firstLineMS ?? -1,line,detail)
            XCTAssertFalse(line.contains(#/^(?:count|allow|budget|estimate|assume|treat|compare|plan for|separate|factor in|distinguish|hold off|don['’]t promise|do not promise)\b/#),
                           "An instruction to the listener is not the reply they should say.")
            XCTAssertTrue(line.contains("prototype") || line.contains("demo"))
            XCTAssertTrue(line.contains("new") && ["endpoint","service","api","way to"].contains(where:line.contains))
            XCTAssertTrue(["access","permission","signed in","signed-in","who can"].contains(where:line.contains))
            XCTAssertFalse(line.contains("seat availability") || line.contains("birch-web"))
            XCTAssertTrue(detail.localizedCaseInsensitiveContains("Seat availability"))
            XCTAssertTrue(detail.contains("Preview"),"The listener should be able to find the switch.")
            XCTAssertTrue(detail.localizedCaseInsensitiveContains("who"),"Spell out the open access decision.")
            XCTAssertTrue(advice.reason.contains("[R2]"),"The control needs its own source.")
            XCTAssertTrue(advice.reason.contains("[R3]"))
            XCTAssertFalse(detail.contains("["))
        }
    }

    func testSignedInSpokenLatencyWhenRequested() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["CHECK_SYNTHETIC_CUE"] == "latency", env["CI"] == nil else { return }
        var times: [Int] = []
        func submit(_ desk: Desk, _ name: String, _ claim: String, speaker: Speaker = .typed,
                    grade: (ReviewRun) -> String) async throws {
            let run = desk.models.live, start = ContinuousClock.now
            let provider = run.perform
            defer { run.perform = provider }
            run.perform = { model,id,key,prompt in
                let sent = ContinuousClock.now
                let result = try await provider(model,id,key,prompt)
                print("Fictional timing",name,"context",start.duration(to:sent),"provider",sent.duration(to:.now),
                      "input bytes",prompt.utf8.count,"line sizes",result.split(whereSeparator:\.isNewline).map(\.count))
                return result
            }
            desk.hear(claim,speaker:speaker)
            while run.busy && start.duration(to:.now) < .seconds(35) {
                try await Task.sleep(for:.milliseconds(5))
            }
            let elapsed = Int(start.duration(to:.now) / .milliseconds(1))
            XCTAssertFalse(run.busy)
            XCTAssertEqual(run.requests.count,1)
            XCTAssertEqual(run.turnID,desk.meeting.turns.last?.id)
            XCTAssertTrue(desk.records.isEmpty)
            if name == "first person" {
                XCTAssertTrue(run.requests.first?.contains("One family pass admits the entire household.") == true)
            }
            let verdict: String
            if !run.error.isEmpty { verdict = "failed" }
            else if run.quiet { verdict = "quiet" }
            else if run.firstLineMS == nil || run.spokenLine == nil { verdict = "withheld" }
            else { verdict = grade(run) }
            let speed = verdict != "specific" ? "excluded" : elapsed < 1000 ? "under 1s" : "late"
            print(name,desk.models.modelLabel,verdict,speed,"elapsed_ms",elapsed,"review_ms",run.firstLineMS ?? -1,
                  run.spokenLine ?? "-",run.recommendation,run.error)
            XCTAssertEqual(verdict,name == "settled" ? "quiet" : "specific")
            if verdict == "specific" { times.append(elapsed) }
        }
        for warm in [false,true] {
            let desk = desk()
            desk.manual = true
            desk.models.liveEnabled = true
            defer { desk.models.endMeeting() }
            desk.inspectWork = { [setupEvidence] _,_,_,_ in setupEvidence }
            if warm {
                desk.models.live.prepareCodex(parallel:false)
                try await Task.sleep(for:.seconds(2))
            }
            try await submit(desk,warm ? "prepared" : "cold",setupClaim,grade:setupGrade)
        }
        let desk = Desk()
        desk.manual = true
        desk.retaining = false
        desk.hear("One family pass admits the entire household.",speaker:.others)
        desk.models.liveEnabled = true
        defer { desk.models.endMeeting() }
        desk.models.live.prepareCodex(parallel:false)
        try await Task.sleep(for:.seconds(2))
        try await submit(desk,"first person","I think the scan count tells us exactly how many people attended.",speaker:.you) { run in
            let line = run.spokenLine?.lowercased() ?? ""
            return ["pass","famil","household","group"].contains(where:line.contains) &&
                ["headcount","people","attend","person","guest","visitor","admit"].contains(where:line.contains) ? "specific" : "vague"
        }
        try await submit(desk,"settled","We already counted every person at the door. The report uses that headcount, and scans are only for passes.") { _ in "repeated" }
        print("Specific and under 1000 ms",times.filter { $0 < 1000 }.count,"of 3 expected interventions")
        if let last = times.indices.last {
            times.sort()
            // With at most three samples the nearest-rank p95 is the maximum.
            print("Specific lines",times.count,"median_ms",(times[last/2]+times[(last+1)/2])/2,"p95_ms",times[last])
        }
    }

    func testSignedInSyntheticCueWhenRequested() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["CHECK_SYNTHETIC_CUE"] == "1", env["CI"] == nil else { return }
        let desk = desk(), run = desk.models.live
        desk.manual = true
        desk.manualSources = [("Guide","The schedule in the prototype uses sample bookings.")]
        desk.models.liveEnabled = true
        let start = ContinuousClock.now
        desk.hear("Morgan took four hours to change the prototype calendar, so delivering the same booking changes in production should only take four hours.")
        for _ in 0..<600 where run.busy { try await Task.sleep(for:.milliseconds(100)) }
        print("Synthetic live",start.duration(to:.now),run.requests.count,run.sources.count,run.error,desk.wording,run.recommendation)
        XCTAssertFalse(desk.wording.isEmpty)
        XCTAssertEqual(run.requests.count,1)
        XCTAssertTrue(desk.records.isEmpty)
    }

    func testSignedInReviewWhenRequested() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["CHECK_SIGNED_IN_REVIEW"] == "1", env["CI"] == nil,
              let root = env["REVIEW_ROOT"], let text = env["REVIEW_CLAIM"] else { return }
        let prior = env["REVIEW_PRIOR_TURN"]
        let desk = Desk(), run = prior == nil ? desk.models.checkRun : desk.models.live
        desk.workRoot = URL(fileURLWithPath:root)
        desk.repositories = await Task.detached { ConnectedSources.catalog() }.value
        desk.updateCatalog([])
        if let prior {
            desk.manual = true
            desk.retaining = false
            desk.project = desk.match(prior)
            desk.hear(prior)
            desk.manualSources = [("Demo notes","The design update touched a prototype. Confirm the scope of the changes.")]
            desk.rebuild()
            while desk.indexing { try await Task.sleep(for:.milliseconds(10)) }
            desk.models.liveEnabled = true
        }
        let start = Date()
        if prior == nil { desk.check.analyze(text,desk:desk,explicit:true) }
        else { desk.hear(text) }
        for _ in 0..<600 where run.busy || desk.check.searching { try await Task.sleep(for:.milliseconds(100)) }
        print("Signed-in review", -start.timeIntervalSinceNow, run.requests.count, run.sources.count, run.error)
        print(run.sources.joined(separator:"\n"),run.answer,separator:"\n")
        XCTAssertFalse(run.busy)
        XCTAssertFalse(run.sources.isEmpty)
        XCTAssertFalse(run.answer.isEmpty)
        XCTAssertTrue((1...2).contains(run.requests.count))
        XCTAssertTrue(desk.records.isEmpty)
    }
}
