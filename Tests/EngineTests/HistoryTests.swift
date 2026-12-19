import XCTest
import CryptoKit
@testable import Engine

final class HistoryTests: XCTestCase {
    func testPrivateRoundTrip() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let key = SymmetricKey(size:.bits256)
        let store = HistoryStore(directory:root,key:key)
        var record = Conversation()
        record.title = "Demo meeting"
        record.turns = (1...305).map { Turn("Sensitive fixture \($0)",speaker:.you) }
        try store.save(record)
        record.questions.append("Which field?")
        try store.save(record)
        let reopened = HistoryStore(directory:root,key:key)
        let records = try reopened.load()
        XCTAssertEqual(records,[record])
        XCTAssertTrue(record.matches("fixture 1"))
        XCTAssertTrue(record.matches("FIELD"))
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at:root,includingPropertiesForKeys:nil).first)
        XCTAssertNil(try Data(contentsOf:file).range(of:Data("Sensitive".utf8)))
        XCTAssertThrowsError(try HistoryStore(directory:root,key:SymmetricKey(size:.bits256)).load())
        try store.remove(record.id)
        XCTAssertTrue(try reopened.load().isEmpty)
    }

    func testNamesAreOnlySuggestionsForExplicitIntroductions() {
        XCTAssertEqual(Turn("Hi, I'm Alex from the product team.",speaker:.others).introducedName,"Alex")
        XCTAssertNil(Turn("I think Alex can help.",speaker:.others).introducedName)
        XCTAssertNil(Turn("I am checking the numbers.",speaker:.others).introducedName)
        XCTAssertNil(Turn("Hi, I'm Alex.",speaker:.you).introducedName)
    }

    func testScope() {
        let names = ["Atlas-os","Atlas-studio"]
        let repos = ["one/Atlas-os","two/Atlas-studio"]
        for title in ["Atlas OS internal","Atlas OS demo"] {
            let match = MeetingContext.match(title,projects:names)
            XCTAssertEqual(MeetingContext.scope(match,projects:names,repositories:repos),"github:one/atlas-os")
        }
        XCTAssertNil(MeetingContext.scope("Atlas",projects:names,repositories:repos))
        XCTAssertNil(MeetingContext.scope("Atlas-os",projects:names,repositories:repos+["three/atlas-os"]))
        XCTAssertNil(MeetingContext.scope(nil,projects:names,repositories:repos))
    }
}
