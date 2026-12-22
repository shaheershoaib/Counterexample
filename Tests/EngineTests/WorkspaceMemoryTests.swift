import XCTest
import SwiftUI
import CryptoKit
import Security
@testable import Engine
@testable import Counterexample

final class WorkspaceMemoryTests: XCTestCase {
    @MainActor private func pressMemoryAction(_ desk: Desk) throws {
        func buttons(_ view: NSView) -> [NSButton] {
            view.subviews.compactMap { $0 as? NSButton } + view.subviews.flatMap(buttons)
        }
        let host = NSHostingView(rootView:MemoryAccessRow(desk:desk).frame(width:480))
        let window = NSWindow(contentRect:NSRect(origin:.zero,size:host.fittingSize),styleMask:.borderless,backing:.buffered,defer:false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let action = try XCTUnwrap(buttons(host).first { $0.isEnabled && !$0.isHiddenOrHasHiddenAncestor })
        action.performClick(nil)
    }

    @MainActor func testRetrySaveAfterUnlockPreservesQueueWithoutReopeningKeychain() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let key = SymmetricKey(size:.bits256), prior = Conversation()
        let authenticated = HistoryStore(directory:root,key:key)
        try authenticated.save(prior)
        let desk = Desk(), archive = HistoryStore(directory:root)
        var reads = 0
        archive.readKey = { _ in
            reads += 1
            return (errSecSuccess,key.withUnsafeBytes { Data($0) })
        }
        desk.startHistory(archive,buildID:nil)
        desk.hear("Retain this while locked.")
        let queued = desk.current
        desk.reset()
        desk.retaining = false
        desk.hear("Never archive this.")
        let obstruction = root.appendingPathComponent(queued.id.uuidString + ".meeting")
        try FileManager.default.createDirectory(at:obstruction,withIntermediateDirectories:false)
        desk.unlockMemory()
        await desk.historyTask?.value
        XCTAssertEqual(desk.memoryState,.ready)
        XCTAssertEqual(desk.pendingCount,1)
        XCTAssertEqual(desk.records,[prior])
        try FileManager.default.removeItem(at:obstruction)
        try pressMemoryAction(desk)
        XCTAssertEqual(reads,1)
        XCTAssertEqual(desk.pendingCount,0)
        XCTAssertFalse(desk.retaining)
        let recovered = try authenticated.load()
        XCTAssertEqual(recovered.count,2)
        XCTAssertTrue(recovered.contains(prior))
        XCTAssertTrue(recovered.contains(queued))
    }

    @MainActor func testOpeningViewsDoesNotRequestMemoryUntilButtonPress() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let desk = Desk(), archive = HistoryStore(directory:root)
        let key = SymmetricKey(size:.bits256), prior = Conversation()
        try HistoryStore(directory:root,key:key).save(prior)
        var reads = 0
        archive.readKey = { _ in
            reads += 1
            return reads == 1 ? (errSecUserCanceled,nil) : (errSecSuccess,key.withUnsafeBytes { Data($0) })
        }
        desk.startHistory(archive,buildID:nil)
        desk.manual = true
        desk.hear("Keep this meeting.")
        desk.draft = "Keep this draft."
        for surface in Desk.Surface.allCases {
            desk.surface = surface
            let size = NSHostingView(rootView:Workspace(desk:desk)).fittingSize
            XCTAssertEqual(size.width,surface == .memory ? 844 : 536,accuracy:1)
            XCTAssertLessThanOrEqual(size.height,740)
        }
        _ = NSHostingView(rootView:EntrySheet(desk:desk,kind:.listen)).fittingSize
        XCTAssertEqual(reads,0)
        try pressMemoryAction(desk)
        await desk.historyTask?.value
        XCTAssertEqual(desk.memoryState,.locked)
        XCTAssertTrue(desk.records.isEmpty)
        XCTAssertEqual(desk.pendingCount,1)
        try pressMemoryAction(desk)
        await desk.historyTask?.value
        XCTAssertEqual(reads,2)
        XCTAssertTrue(desk.records.contains(prior))
        XCTAssertTrue(desk.currentSaved)
        XCTAssertEqual(desk.pendingCount,0)
        XCTAssertEqual(desk.surface,.memory)
        XCTAssertEqual(desk.draft,"Keep this draft.")
        XCTAssertNil(desk.audio.status)
    }

    @MainActor func testTypedPreparedExplanationStaysInsideLive() async throws {
        _ = NSApplication.shared
        let desk = Desk(), run = desk.models.live
        desk.retaining = false
        desk.manual = true
        desk.models.liveEnabled = true
        let extra = "If two family members share a phone, one booking could replace the other when we match by phone alone."
        var calls = 0
        run.perform = { _,_,_,_ in
            calls += 1
            return "ASK: Can several people share the same number?\nThe rule assumes one number per person.\nWHY: " + extra
        }
        desk.hear("All we need is a phone number to match returning guests.")
        while run.busy { try await Task.sleep(for:.milliseconds(10)) }
        XCTAssertEqual(run.example,extra)
        let size = NSHostingView(rootView:Workspace(desk:desk)).fittingSize
        XCTAssertEqual(size.width,536,accuracy:1)
        XCTAssertLessThanOrEqual(size.height,740)
        let turn = try XCTUnwrap(run.turnID)
        let support = LiveSupport(advice:try XCTUnwrap(run.advice(for:turn)),copy:{ _ in })
        XCTAssertEqual(support.title,"Show example")
        let host = NSHostingView(rootView:support.frame(width:Workspace.panelWidth - 48))
        let collapsed = host.fittingSize
        let window = NSWindow(contentRect:NSRect(origin:.zero,size:collapsed),styleMask:.borderless,backing:.buffered,defer:false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        func disclosure(_ view: NSView) -> NSButton? {
            view as? NSButton ?? view.subviews.lazy.compactMap(disclosure).first
        }
        try XCTUnwrap(disclosure(host)).performClick(nil)
        try await Task.sleep(for:.milliseconds(40))
        XCTAssertGreaterThan(host.fittingSize.height,collapsed.height)
        XCTAssertFalse(String(decoding:try JSONEncoder().encode(desk.current),as:UTF8.self).contains(extra))
        desk.hear("How so?")
        XCTAssertTrue(run.prepared)
        XCTAssertNil(run.example)
        XCTAssertNil(run.history[turn]?.example)
        XCTAssertEqual(run.spokenLine,extra)
        XCTAssertEqual(calls,1)
        XCTAssertTrue(desk.records.isEmpty)
        desk.clearSources()
        XCTAssertTrue(run.history.isEmpty)
        XCTAssertNil(run.spokenLine)
    }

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
