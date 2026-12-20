import XCTest
@testable import Counterexample
@testable import Engine

@MainActor
final class LivePerformanceTests: XCTestCase {
    func testLiveScale() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["CX_MEASURE_DIR"] else { return }
        let root = URL(fileURLWithPath:path)
        let history = try JSONDecoder().decode([String:Int].self,from:Data(try XCTUnwrap(env["CX_HISTORY"]).utf8))
        let edits = try XCTUnwrap(Int(env["CX_UI"] ?? ""))
        let claim = "Sam made UI updates in hours, so changes should be easy across all apps."
        var report = [String:Any]()
        for (name,count) in [("typed",6),("audio",12),("conversation",0)] {
            let audio = name == "audio", git = count > 0
            let repos = Array(history.keys.sorted().prefix(count))
            var meeting = Meeting()
            if audio {
                for i in 1...299 { meeting.hear("Agenda note for item \(i).") }
            }
            var samples = [[String:Any]]()
            var turns = 0
            for _ in 0...20 {
                let desk = Desk(), run = desk.models.live
                desk.meeting = meeting
                desk.retaining = false
                if git { desk.workRoot = root }
                desk.repositories = repos.map { "Example/" + $0 }
                desk.updateCatalog([])
                desk.models.automaticLive = true
                if audio { desk.routeAudio(.system) } else { desk.manual = true }
                var calls = 0, delivered = false
                let line = git ? "The demo simulates roles, but production may need to enforce permissions." :
                    "If the edit changes saved data, it may need server work."
                run.perform = { provider,_,_,prompt in
                    calls += 1
                    let complete = git ? (run.sources.count == 6 && run.sources.allSatisfy { prompt.contains($0) }
                        && prompt.contains("simulated role selection")) : !prompt.contains("[R")
                    delivered = provider == .codex && prompt.contains(claim) && !prompt.contains("other-") && complete
                    return "SAY: " + line + (git ? "\nThe demo simulates role selection [R3]." : "\nOne project cannot establish effort for another.")
                }
                let start = ContinuousClock.now
                if audio { desk.audio.onTurn?(.system,claim,nil) }
                else { desk.draft = claim; desk.submit() }
                while run.busy && start.duration(to:.now) < .seconds(3) {
                    try await Task.sleep(for:.milliseconds(3),tolerance:.milliseconds(1))
                }
                let result = [desk.wording,run.recommendation] + run.evidence
                let bytes = try JSONEncoder().encode(result).count
                let ms = start.duration(to:.now) / .milliseconds(1)
                let facts = run.sources.joined()
                let grounded = git ? (run.sources.count == 6 && run.sources[2].contains("simulated role selection")
                    && facts.contains("/api/booking/") && facts.contains("/api/bookings/") && run.recommendation.contains("[R3]"))
                    : run.evidence.isEmpty && !run.recommendation.contains("[")
                turns = desk.meeting.turns.count
                if !delivered || !grounded || desk.wording != line || calls != 1 {
                    print("Live benchmark",name,samples.count,ms,"ms",calls,"calls",run.sources.count,
                          "records, delivered",delivered,"grounded",grounded,run.limitation ?? run.error)
                }
                let checks: [String:Any] = ["records":run.sources.count,"grounded":grounded && delivered,
                    "wording":!run.busy && desk.wording == line && run.error.isEmpty,
                    "unsaved":desk.records.isEmpty && desk.current.turns.isEmpty,
                    "automatic":desk.project == nil && desk.models.liveEnabled && calls == 1]
                samples.append(["ms":ms,"bytes":bytes,"trips":calls,"checks":checks])
            }
            let volume = git ? ["repositories":repos.count,"history":repos.compactMap { history[$0] }.max() ?? 0] : ["turns":turns]
            let skew = git ? ["sparse":repos.filter { history[$0] == 1 }.count,"uiCommits":edits,"turns":turns] :
                ["withoutProject":repos.isEmpty ? turns : 0]
            report[name] = ["volume":volume,"distribution":skew,"concurrency":1,"first":samples.removeFirst(),"warm":samples]
        }
        try JSONSerialization.data(withJSONObject:report).write(to:root.appendingPathComponent(".measurements"))
    }
}
