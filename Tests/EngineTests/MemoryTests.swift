import XCTest
@testable import Engine

final class MemoryTests: XCTestCase {
    func testQuestionAndDecisionProvenance() {
        var row = Conversation()
        row.turns = [Turn("Hi there.",speaker:.others),
                     Turn("How many people reviewed it?",speaker:.you),
                     Turn("Is this a spoken question?",speaker:.typed),
                     Turn("We agreed to use the billing address.",speaker:.others),
                     Turn("The approval is still blocked.",speaker:.room),
                     Turn("Did we decide on Monday?",speaker:.others)]
        row.questions = ["Who should sign off?"]
        row.saved = row.questions
        let review = Review(row)
        XCTAssertEqual(review.heard.map(\.id),[row.turns[1].id,row.turns[5].id])
        XCTAssertEqual(review.decisions.map(\.id),[row.turns[3].id])
        XCTAssertEqual(review.followUps.map(\.id),[row.turns[4].id])
        XCTAssertTrue(review.title.contains("reviewed"))
        XCTAssertEqual(review.otherSuggestions,row.questions)
    }

    func testChallengeAndEvidenceSearch() throws {
        var row = Conversation(), coach = Coach()
        let turn = Turn("Are we pulling the wrong mailing field?",speaker:.others)
        row.turns = [turn]
        coach.add("The mailing field is Recipient Address.",source:"Source guide")
        let cue = try XCTUnwrap(coach.suggest(turn.text))
        row.capture(cue,at:turn)
        row.questions = [cue.question]
        XCTAssertTrue(row.contains("recipient",in:[row]))
        XCTAssertTrue(row.contains("intended source",in:[row]))
        XCTAssertFalse(row.contains("absent",in:[row]))
        XCTAssertTrue(Review(row).otherSuggestions.isEmpty)
    }
}
