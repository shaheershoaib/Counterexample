import XCTest
import CryptoKit
import LocalAuthentication
import Security
@testable import Engine

final class HistoryTests: XCTestCase {
    func testSilentDenialNeverRetriesOnSaveOrReplacesArchive() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let key = SymmetricKey(size:.bits256), record = Conversation()
        try HistoryStore(directory:root,key:key).save(record)
        let file = root.appendingPathComponent(record.id.uuidString + ".meeting")
        let original = try Data(contentsOf:file)
        let store = HistoryStore(directory:root)
        var probes = [Bool](), response: (OSStatus,Data?) = (errSecInteractionNotAllowed,nil)
        store.readKey = { request in
            XCTAssertEqual(request[kSecAttrAccount as String] as? String,"archive-v1")
            XCTAssertEqual(request[kSecAttrService as String] as? String,"local.counterexample.meetings.history")
            let context = request[kSecUseAuthenticationContext as String] as? LAContext
            probes.append(context?.interactionNotAllowed == true)
            return response
        }
        store.addKey = { _ in XCTFail("Must never replace an existing key"); return errSecDuplicateItem }
        XCTAssertThrowsError(try store.unlock(interactive:false))
        for _ in 0..<3 { XCTAssertThrowsError(try store.save(record)) }
        XCTAssertThrowsError(try store.remove(record.id))
        XCTAssertEqual(probes,[true])
        for failure: (OSStatus,Data?) in [(errSecUserCanceled,nil),(errSecItemNotFound,nil),
                                         (errSecSuccess,Data(count:16)),(errSecSuccess,Data(count:32))] {
            response = failure
            XCTAssertThrowsError(try store.unlock(interactive:true))
            XCTAssertThrowsError(try store.save(record))
        }
        XCTAssertEqual(try Data(contentsOf:file),original)
        response = (errSecSuccess,key.withUnsafeBytes { Data($0) })
        XCTAssertEqual(try store.unlock(interactive:true),[record])
        XCTAssertEqual(probes,[true,false,false,false,false,false])
    }

    func testNewArchiveNeedsExplicitSetupAndCreatesOnlyOnce() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let store = HistoryStore(directory:root)
        var inserts = 0
        store.readKey = { _ in (errSecItemNotFound,nil) }
        store.addKey = { query in
            inserts += 1
            XCTAssertEqual((query[kSecValueData as String] as? Data)?.count,32)
            XCTAssertNil(query[kSecUseAuthenticationContext as String])
            XCTAssertNil(query[kSecReturnData as String])
            return errSecSuccess
        }
        XCTAssertThrowsError(try store.unlock(interactive:false))
        XCTAssertThrowsError(try store.save(Conversation()))
        XCTAssertEqual(inserts,0)
        XCTAssertTrue(try store.unlock(interactive:true).isEmpty)
        let record = Conversation()
        try store.save(record)
        XCTAssertEqual(try store.load(),[record])
        XCTAssertEqual(inserts,1)
    }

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
