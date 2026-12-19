import XCTest
@testable import Engine

final class RecallTests: XCTestCase {
    func testAttributionAndCommitments() {
        var m = Meeting()
        m.hear("Are we pulling the wrong account field?",speaker:.others,voice:2)
        m.hear("Which field did you say was wrong?",speaker:.you)
        XCTAssertEqual(m.cueTurn?.voice,2)
        m.hear("I'll deliver the invoice export by Friday.",speaker:.you)
        XCTAssertEqual(m.cue?.kind,"Commitment")
        XCTAssertEqual(m.cueTurn?.speaker,.you)
        XCTAssertTrue(m.context.first?.hasPrefix("Speaker 2") == true)
    }

    func testCommitmentAndCorrections() {
        var prior = Conversation()
        prior.project = "one"
        prior.turns = [Turn("I’ll deliver the invoice export on Friday.",speaker:.you)]
        let later = Date().addingTimeInterval(1)
        let phrase = "The invoice export ships on Monday."
        XCTAssertEqual(Recall([prior],scope:"one",before:later).suggest(phrase)?.kind,"Possible change")
        prior.turns.append(Turn("We agreed the invoice export is due Monday.",speaker:.others))
        XCTAssertEqual(Recall([prior],scope:"one",before:later).suggest(phrase)?.hits.first?.line,2)
    }

    func testRecallGuardsAndResolution() throws {
        var prior = Conversation()
        prior.title = "Invoice review"
        prior.project = "one"
        prior.turns = [Turn("We agreed the invoice export ships on Friday.",speaker:.others,voice:1),
                       Turn("The receipt import mapping is still blocked.",speaker:.you)]
        prior.names[1] = "Alex"
        let cutoff = prior.updated.addingTimeInterval(1)
        var m = Meeting()
        let phrase = "The invoice export is due Monday."
        XCTAssertNil(Recall([prior],scope:"two",before:cutoff).suggest(phrase))
        XCTAssertNil(Recall([prior],scope:"one",before:prior.updated).suggest(phrase))
        XCTAssertNil(Recall([prior],scope:nil,before:cutoff).suggest(phrase))
        m.recall = Recall([prior],scope:"one",before:cutoff)
        m.hear(phrase,speaker:.you)
        XCTAssertEqual(m.cue?.kind,"Possible change")
        XCTAssertTrue(try XCTUnwrap(m.cue?.hits.first).source.contains("Alex"))
        XCTAssertEqual(m.cue?.hits.first?.line,1)
        XCTAssertNil(m.recall.suggest("Friday is going to be good."))
        XCTAssertEqual(m.recall.suggest("The receipt import mapping is ready to review.")?.kind,"Open issue")
        prior.turns.append(Turn("The receipt import mapping is resolved.",speaker:.others))
        XCTAssertNil(Recall([prior],scope:"one",before:cutoff).suggest("How about receipt import mapping?"))
    }
}
