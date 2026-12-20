import AppKit
import Carbon.HIToolbox
import XCTest
@testable import Counterexample

final class SelectionTests: XCTestCase {
    func testProtectedAndDeniedNeverReadContents() {
        var reads = 0
        for flags in [(false,false),(true,true)] {
            let result = Selection.read(allowed:flags.0,secure:flags.1) { reads += 1; return "private" }
            XCTAssertNil(result.text)
            XCTAssertNotNil(result.notice)
        }
        XCTAssertEqual(reads,0)
        XCTAssertNil(Selection.read(allowed:true,secure:false) { " \n" }.text)
        XCTAssertNil(Selection.read(allowed:true,secure:false) { String(repeating:"x",count:16001) }.text)
    }

    @MainActor func testExplicitServiceUsesOnlySuppliedText() {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setString("  Every purchase gets a receipt.  ",forType:.string)
        var result: Selection?
        let service = SelectionService { result = $0 }
        var error: NSString?
        let secure = IsSecureEventInputEnabled()
        service.checkSelection(board,userData:nil,error:&error)
        if secure {
            XCTAssertNil(result?.text)
            XCTAssertEqual(result?.notice,"Protected input. Choose non-sensitive text in another field.")
        } else {
            XCTAssertEqual(result?.text,"Every purchase gets a receipt.")
            XCTAssertNil(result?.notice)
        }
        let unprotected = Selection.read(allowed:true,secure:false) { board.string(forType:.string) }
        XCTAssertEqual(unprotected.text,"Every purchase gets a receipt.")
        XCTAssertNil(error)
        XCTAssertEqual(board.string(forType:.string),"  Every purchase gets a receipt.  ")
    }
}
