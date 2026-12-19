import XCTest
import CryptoKit
@testable import Engine
@testable import Counterexample

final class WorkspaceMemoryTests: XCTestCase {
    @MainActor func testPersistentChallengesAndDeletion() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let store = HistoryStore(directory:root,key:SymmetricKey(size:.bits256))
        let desk = Desk()
        desk.openHistory(store)
        desk.setLocalProject("Birch")
        desk.hear("We agreed to ship the billing import Friday.",speaker:.others,voice:1)
        let source = desk.current.id
        desk.reset()
        desk.setLocalProject("Birch")
        desk.hear("The billing import will ship Monday.",speaker:.others,voice:2)
        desk.refresh()
        let question = try XCTUnwrap(desk.meeting.cue?.question)
        desk.bookmark(question)
        let record = try XCTUnwrap(try store.load().first { $0.id == desk.current.id })
        XCTAssertEqual(record.challenges?.count,1)
        let event = try XCTUnwrap(record.challenges?.first)
        XCTAssertEqual(event.id,record.turns.first?.id)
        XCTAssertEqual(event.question,question)
        XCTAssertFalse(event.assumption.isEmpty)
        let reference = try XCTUnwrap(event.citations.first)
        XCTAssertTrue(reference.resolve(in:desk.records,scope:record.project)?.text.contains("Friday") == true)
        XCTAssertNil(reference.resolve(in:desk.records,scope:"custom:different"))
        desk.rename(source,voice:1,name:"Sam")
        XCTAssertTrue(reference.resolve(in:desk.records,scope:record.project)?.source.contains("Sam") == true)
        desk.check.useModel = false
        desk.check.analyze("Birch billing import will ship Monday.",desk:desk)
        XCTAssertEqual(desk.check.cue?.hits.first?.meetingID,source)
        desk.deleteMeeting(source)
        XCTAssertNil(desk.check.cue)
        XCTAssertNil(reference.resolve(in:desk.records,scope:record.project))
        desk.deleteMeeting(record.id)
        XCTAssertNil(desk.current.challenges)
        desk.reset()
        desk.retaining = false
        desk.hear("Everyone automatically receives a refund.",speaker:.others)
        XCTAssertNil(desk.current.challenges)
        XCTAssertTrue(try store.load().isEmpty)
    }

    func testEarlierArchiveDecodes() throws {
        let data = try JSONEncoder().encode(Conversation())
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with:data) as? [String:Any])
        old["challenges"] = nil
        let row = try JSONDecoder().decode(Conversation.self,from:JSONSerialization.data(withJSONObject:old))
        XCTAssertNil(row.challenges)
    }
}
