import XCTest
@testable import Engine

final class CodexReviewTests: XCTestCase {
    private let opening = """
    {"type":"thread.started","thread_id":"fixture"}
    {"type":"turn.started"}

    """
    private let answer = #"{"type":"item.completed","item":{"type":"agent_message","text":"The prototype shows the screen only."}}"#
    private let end = "\n" + #"{"type":"turn.completed","usage":{"input_tokens":20,"output_tokens":8}}"#

    @MainActor private final class Stub: LiveCodex.Transport {
        var starts: [String] = []
        var turns: [String] = []
        var subscribed = false
        var hold = false
        var reusable = true
        var failed = false
        var holdStart = false
        var cancelledStart = false
        var isRunning = true

        func start(_ model: String) async throws -> String {
            XCTAssertFalse(subscribed)
            subscribed = true
            starts.append(model)
            if holdStart {
                do { try await Task.sleep(for:.seconds(5)) }
                catch { cancelledStart = true; throw error }
            }
            return String(starts.count)
        }

        func turn(_ thread: String, _ prompt: String, sent: ContinuousClock.Instant,
                  setupMS: Int) async throws -> (String,LiveCodex.Timing) {
            XCTAssertTrue(subscribed)
            turns.append(thread + ":" + prompt)
            if hold { try await Task.sleep(for:.seconds(5)) }
            if failed { throw CodexReview.Failure.unavailable }
            subscribed = false
            return ("PASS",LiveCodex.Timing(reusable:reusable))
        }
    }

    @MainActor func testLivePreparesOnlyEmptyThreadsAndReusesAfterUnsubscribe() async throws {
        let session = LiveCodex(), first = Stub(), second = Stub()
        var pool = [first,second]
        session.open = { pool.removeFirst() }
        session.prepare(parallel:true,model:"a")
        for _ in 0..<100 where first.starts.isEmpty || second.starts.isEmpty { try await Task.sleep(for:.milliseconds(5)) }
        XCTAssertEqual(first.starts,["a"])
        XCTAssertEqual(second.starts,["a"])
        XCTAssertTrue(first.turns.isEmpty && second.turns.isEmpty)
        _ = try await session.review("one",model:"a")
        _ = try await session.review("two",model:"a")
        _ = try await session.review("three",model:"a")
        XCTAssertEqual(Set([first.turns,second.turns]),Set([["1:one","2:three"],["1:two"]]))
        session.close()
    }

    @MainActor func testLivePreparationIsBoundToModelAndScope() async throws {
        let session = LiveCodex(), old = Stub(), next = Stub()
        var pool = [old,next]
        session.open = { pool.removeFirst() }
        session.prepare(parallel:true,model:"--invalid")
        await Task.yield()
        XCTAssertEqual(pool.count,2)
        session.prepare(parallel:false,model:"a")
        for _ in 0..<100 where old.starts.isEmpty { try await Task.sleep(for:.milliseconds(5)) }
        next.hold = true
        let pending = Task { try await session.review("one",model:"b") }
        for _ in 0..<100 where next.turns.isEmpty { try await Task.sleep(for:.milliseconds(5)) }
        session.close()
        do {
            _ = try await pending.value
            XCTFail("Closed meeting returned an answer")
        } catch is CancellationError {}
        XCTAssertEqual(old.turns,[])
        XCTAssertEqual(next.starts,["b"])
        XCTAssertEqual(next.turns,["1:one"])
    }

    @MainActor func testLivePreparationCancelsOnModelChangeAndNeverRetriesASentTurn() async throws {
        let session = LiveCodex(), old = Stub(), unclosed = Stub(), failed = Stub(), replacement = Stub()
        old.holdStart = true
        unclosed.reusable = false
        failed.failed = true
        var pool = [old,unclosed,failed,replacement]
        session.open = { pool.removeFirst() }
        session.prepare(parallel:false,model:"old")
        for _ in 0..<100 where old.starts.isEmpty { try await Task.sleep(for:.milliseconds(5)) }
        session.prepare(parallel:false)
        _ = try await session.review("one",model:"")
        for _ in 0..<50 where failed.starts.isEmpty { try await Task.sleep(for:.milliseconds(3)) }
        XCTAssertEqual(failed.starts,["gpt-6.2-sol"])
        XCTAssertTrue(failed.turns.isEmpty)
        do {
            _ = try await session.review("two",model:"")
            XCTFail("A failed turn was returned")
        } catch { XCTAssertEqual(error as? CodexReview.Failure,.unavailable) }
        XCTAssertTrue(old.cancelledStart)
        XCTAssertTrue(old.turns.isEmpty)
        XCTAssertEqual(unclosed.starts,["gpt-6.2-sol"])
        XCTAssertEqual(unclosed.turns,["1:one"])
        XCTAssertEqual(failed.turns,["1:two"])
        for _ in 0..<50 where replacement.starts.isEmpty { try await Task.sleep(for:.milliseconds(3)) }
        XCTAssertEqual(replacement.starts,["gpt-6.2-sol"])
        XCTAssertTrue(replacement.turns.isEmpty)
        session.close()
    }

    @MainActor func testLiveCancellationRefillsEmptyThreadWithoutReplayingContent() async throws {
        let session = LiveCodex(), first = Stub(), spare = Stub()
        first.hold = true
        var pool = [first,spare]
        session.open = { pool.removeFirst() }
        session.prepare(parallel:false,model:"sample")
        let pending = Task { try await session.review("one",model:"sample") }
        for _ in 0..<100 where first.turns.isEmpty { try await Task.sleep(for:.milliseconds(5)) }
        pending.cancel()
        do {
            _ = try await pending.value
            XCTFail("Cancelled turn returned a result")
        } catch is CancellationError {}
        for _ in 0..<50 where spare.starts.isEmpty { try await Task.sleep(for:.milliseconds(3)) }
        XCTAssertEqual(first.turns,["1:one"])
        XCTAssertEqual(spare.starts,["sample"])
        XCTAssertTrue(spare.turns.isEmpty)
        session.close()
    }

    @MainActor func testLiveSkipsAnExitedProcessBeforeSending() async throws {
        let session = LiveCodex(), expired = Stub(), replacement = Stub()
        var pool = [expired,replacement]
        session.open = { pool.removeFirst() }
        session.prepare(parallel:false,model:"demo")
        for _ in 0..<100 where expired.starts.isEmpty { try await Task.sleep(for:.milliseconds(5)) }
        expired.isRunning = false
        _ = try await session.review("one",model:"demo")
        XCTAssertTrue(expired.turns.isEmpty)
        XCTAssertEqual(replacement.starts.first,"demo")
        XCTAssertEqual(replacement.turns,["1:one"])
        session.close()
    }

    @MainActor func testParallelRefillLeavesBusySlotAloneAndDoesNotRetryFailedWarmup() async throws {
        let session = LiveCodex(), first = Stub(), second = Stub()
        first.hold = true
        second.hold = true
        var opens = 0
        session.open = {
            opens += 1
            guard opens <= 2 else { throw CodexReview.Failure.unavailable }
            return opens == 1 ? first : second
        }
        session.prepare(parallel:true)
        let a = Task { try await session.review("one",model:"") }
        let b = Task { try await session.review("two",model:"") }
        for _ in 0..<100 where first.turns.isEmpty || second.turns.isEmpty { try await Task.sleep(for:.milliseconds(5)) }
        a.cancel()
        _ = try? await a.value
        for _ in 0..<100 where opens < 3 { try await Task.sleep(for:.milliseconds(5)) }
        await Task.yield()
        XCTAssertEqual(opens,3)
        session.close()
        _ = try? await b.value
        await Task.yield()
        XCTAssertEqual(opens,3)
    }

    @MainActor func testLiveRejectsKeyShapedModelsBeforeOpeningATransport() async throws {
        let session = LiveCodex(), stub = Stub()
        var attempts = 0
        session.open = { attempts += 1; return stub }
        let fakeKey = "sk-" + String(repeating:"fictional",count:4)
        session.prepare(parallel:false,model:fakeKey)
        do {
            _ = try await session.review("synthetic",model:fakeKey)
            XCTFail("Accepted a key-shaped model")
        } catch { XCTAssertEqual(error as? CodexReview.Failure,.settings) }
        XCTAssertEqual(attempts,0)
        session.close()
    }

    @MainActor func testLiveNeverLeasesMoreThanThePreparedSlots() async throws {
        let session = LiveCodex(), first = Stub(), spare = Stub()
        first.hold = true
        var pool = [first,spare]
        session.open = { pool.removeFirst() }
        session.prepare(parallel:false)
        let pending = Task { try await session.review("one",model:"") }
        for _ in 0..<100 where first.turns.isEmpty { try await Task.sleep(for:.milliseconds(5)) }
        do {
            _ = try await session.review("two",model:"")
            XCTFail("An excess turn started")
        } catch { XCTAssertEqual(error as? CodexReview.Failure,.unavailable) }
        session.close()
        _ = try? await pending.value
        XCTAssertTrue(spare.starts.isEmpty)
    }

    func testBothLaunchModesDisableCurrentIncrementalTools() throws {
        for server in [true,false] {
            let task = try CodexReview.command(model:"fictional",directory:FileManager.default.temporaryDirectory,server:server)
            let args = try XCTUnwrap(task.arguments)
            let disabled = Set(zip(args,args.dropFirst()).compactMap { $0 == "--disable" ? $1 : nil })
            XCTAssertTrue(args.contains("--strict-config"))
            XCTAssertTrue(disabled.isSuperset(of:["incremental_tools","incremental_tools_legacy","incremental_exec_tools"]))
            XCTAssertFalse(disabled.contains("incremental_tools_legacy_gcp"))
        }
    }

    @MainActor func testInstalledCodexStartsIsolatedThreadWhenRequested() async throws {
        guard ProcessInfo.processInfo.environment["CHECK_CODEX_STARTUP"] == "1" else { return }
        let channel = try await LiveCodex().open()
        let id = try await channel.start("gpt-6.2-sol")
        XCTAssertFalse(id.isEmpty)
    }

    func testLiveProcessHasNoToolsOrUserSettings() throws {
        let task = try CodexReview.command(model:"fictional",directory:FileManager.default.temporaryDirectory,server:true)
        let args = try XCTUnwrap(task.arguments)
        XCTAssertTrue(args.contains("app-server"))
        XCTAssertTrue(args.contains("--stdio"))
        XCTAssertTrue(args.contains("--strict-config"))
        XCTAssertFalse(args.contains("exec"))
        XCTAssertTrue(args.contains("web_search=\"disabled\""))
        XCTAssertTrue(args.contains { $0.contains("toml") && $0.contains("deny file-read") })
        XCTAssertTrue(args.contains { $0.contains("deny process-exec") })
        XCTAssertFalse(args.joined().contains("auth.json"))
        XCTAssertEqual(Set(task.environment?.keys.map { $0 } ?? []),["HOME","LANG","PATH","TMPDIR"])
    }

    func testLiveRequiresPrivateFreshThreadAndRequestedModel() throws {
        let fresh: [String:Any] = ["id":"test","ephemeral":true,"preview":"","turns":[],"path":NSNull(),"forkedFromId":NSNull()]
        let metadata: [String:Any] = ["thread":fresh,
            "model":"sample","modelProvider":"openai","serviceTier":"default","approvalPolicy":"never","isolatedDynamicTools":true,
            "instructionSources":[String](),"sandbox":["type":"readOnly","networkAccess":false] as [String:Any]]
        XCTAssertEqual(try LiveCodex.thread(metadata,model:"sample"),"test")
        var priority = metadata
        priority["serviceTier"] = "priority"
        XCTAssertThrowsError(try LiveCodex.thread(priority,model:"sample"))
        for (field,value) in [("preview","old content" as Any),("turns",["stale"]),("path","saved"),
                              ("forkedFromId","another"),("ephemeral",false)] {
            var unsafe = metadata, thread = fresh
            thread[field] = value
            unsafe["thread"] = thread
            XCTAssertThrowsError(try LiveCodex.thread(unsafe,model:"sample"),field)
        }
        for key in metadata.keys {
            var missing = metadata
            missing.removeValue(forKey:key)
            XCTAssertThrowsError(try LiveCodex.thread(missing,model:"sample"))
        }
        for (key,value) in [("model","other" as Any),("modelProvider","proxy"),("isolatedDynamicTools",false),
                            ("instructionSources",["file"]),("thread",["id":"test","ephemeral":false] as [String:Any]),
                            ("sandbox",["type":"readOnly","networkAccess":true] as [String:Any])] {
            var unsafe = metadata
            unsafe[key] = value
            XCTAssertThrowsError(try LiveCodex.thread(unsafe,model:"sample"))
        }
    }

    func testLiveAcceptsOnlyOneFinalAnswerInTheCurrentCompletedTurn() throws {
        typealias Object = [String:Any]
        let answer: Object = ["type":"agentMessage","phase":"final_answer","text":"PASS"]
        func item(_ message:Object) -> Object {
            ["threadId":"scope","turnId":"current","item":message]
        }
        var reply = LiveCodex.Reply(thread:"scope",turn:"current")
        let done: Object = ["threadId":"scope","turn":["id":"current","status":"completed"]]
        XCTAssertThrowsError(try reply.receive("turn/completed",done))
        for bad in [["type":"commandExecution"],["type":"agentMessage","phase":"commentary","text":"PASS"]] {
            XCTAssertThrowsError(try reply.receive("item/completed",item(bad)))
        }
        for key in ["turnId","threadId"] {
            var wrong = item(answer)
            wrong[key] = "old"
            XCTAssertThrowsError(try reply.receive("item/completed",wrong))
        }
        XCTAssertNil(try reply.receive("item/completed",item(answer)))
        XCTAssertThrowsError(try reply.receive("item/completed",item(answer)))
        XCTAssertThrowsError(try reply.receive("turn/completed",["threadId":"scope","turn":["id":"current","status":"interrupted"]]))
        XCTAssertEqual(try reply.receive("turn/completed",done),"PASS")
    }

    func testLiveTimingsSeparatePartialOutputFromCompletedTurnAndCleanup() throws {
        var reply = LiveCodex.Reply(thread:"test",turn:"current")
        var fragment: [String:Any] = ["threadId":"test","turnId":"old","delta":"draft"]
        XCTAssertNil(try reply.receive("item/agentMessage/delta",fragment,elapsedMS:10))
        XCTAssertEqual(reply.timing.firstDeltaMS,-1)
        fragment["turnId"] = "current"
        XCTAssertNil(try reply.receive("item/agentMessage/delta",fragment,elapsedMS:200))
        XCTAssertNil(try reply.receive("item/agentMessage/delta",fragment,elapsedMS:210))
        XCTAssertEqual(reply.timing.firstDeltaMS,200)
        XCTAssertNil(reply.text)
        let item: [String:Any] = ["threadId":"test","turnId":"current",
                                 "item":["type":"agentMessage","phase":"final_answer","text":"PASS"]]
        XCTAssertNil(try reply.receive("item/completed",item,elapsedMS:950))
        XCTAssertEqual(reply.timing.itemMS,950)
        XCTAssertEqual(reply.timing.turnMS,-1)
        let done: [String:Any] = ["threadId":"test","turn":["id":"current","status":"completed"]]
        XCTAssertEqual(try reply.receive("turn/completed",done,elapsedMS:1120),"PASS")
        XCTAssertEqual(reply.timing.turnMS,1120)
        for status in [nil,"notLoaded","notSubscribed","unsubscribed"] as [String?] {
            var sample = reply.timing
            sample.finish(unsubscribe:status,elapsedMS:1155)
            XCTAssertEqual(sample.cleanupMS,35)
            XCTAssertEqual(sample.reusable,status == "unsubscribed")
        }
    }

    func testInvocationUsesIsolatedStdinAndNoCredentialEnvironment() throws {
        let task = try CodexReview.command(model:"gpt-test",directory:FileManager.default.temporaryDirectory)
        let args = try XCTUnwrap(task.arguments)
        XCTAssertEqual(task.executableURL?.path,"/usr/bin/sandbox-exec")
        XCTAssertEqual(args.last,"-")
        for value in ["exec","--json","--ephemeral","--ignore-user-config","read-only","gpt-test",
                      "skills.include_instructions=false","project_doc_max_bytes=0","web_search=\"disabled\""] {
            XCTAssertTrue(args.contains(value),value)
        }
        for feature in ["shell_tool","apps","plugins","hooks","multi_agent","image_generation"] {
            XCTAssertTrue(zip(args,args.dropFirst()).contains { $0 == "--disable" && $1 == feature },feature)
        }
        XCTAssertFalse(args.joined().contains("auth.json"))
        XCTAssertTrue(Set(try XCTUnwrap(task.environment).keys).isSubset(of:["HOME","LANG","PATH","TMPDIR"]))
        for value in ["--help","abc def","x\n--search","test/../../key"] {
            XCTAssertThrowsError(try CodexReview.command(model:value,directory:FileManager.default.temporaryDirectory))
        }
    }

    private func process(_ path: String = "/bin/cat", _ arguments: [String] = []) -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath:path)
        process.arguments = arguments
        return process
    }

    func testOneFinishedTurnFromStdinOnly() async throws {
        let reply = try await CodexReview.invoke(process(),prompt:opening + answer + end)
        XCTAssertEqual(reply,"The prototype shows the screen only.")
    }

    func testDisabledCodeHostWarningAllowsOnlyFinalText() async throws {
        let warning = #"{"type":"item.completed","item":{"type":"error","severity":"warning","message":"Code Mode is unavailable because code-mode host is disabled."}}"#
        let turn = #"{"type":"turn.started"}"#
        let start = opening.replacingOccurrences(of:turn,with:warning + "\n" + turn)
        let final = answer.replacingOccurrences(of:"\"text\":",with:"\"phase\":\"final_answer\",\"text\":")
        let reply = try await CodexReview.invoke(process(),prompt:start + final + end)
        XCTAssertEqual(reply,"The prototype shows the screen only.")
        for value in [(start + final + end).replacingOccurrences(of:"final_answer",with:"commentary"),
                      (start + final + end).replacingOccurrences(of:"Code Mode",with:"Another tool")] {
            do {
                _ = try await CodexReview.invoke(process(),prompt:value)
                XCTFail("Unexpected CLI event accepted")
            } catch { XCTAssertEqual(error as? CodexReview.Failure,.invalid) }
        }
    }

    func testWithholdsToolOutputErrorsAndIncompleteTurns() async {
        let command = #"{"type":"item.completed","item":{"type":"command_execution"}}"#
        let error = #"{"type":"error","message":"private diagnostic"}"#
        for value in [opening + answer,opening + command + "\n" + answer + end,opening + error + "\n" + answer + end,
                      opening + answer + end + "\n" + answer,opening + answer + "\n" + answer + end,
                      opening + end,"private diagnostic",String(repeating:"x",count:8001)] {
            do {
                _ = try await CodexReview.invoke(process(),prompt:value)
                XCTFail("Unsafe response accepted")
            } catch {
                XCTAssertFalse(error.localizedDescription.contains("private diagnostic"))
            }
        }
    }

    func testFailureAndTimeoutDoNotReturnText() async {
        let cases: [(Process,CodexReview.Failure)] = [
            (process("/usr/bin/false"),.unavailable),(process("/bin/sleep",["5"]),.timeout),(process("/usr/bin/yes"),.invalid)
        ]
        for (child,expected) in cases {
            let start = Date()
            do {
                _ = try await CodexReview.invoke(child,prompt:"Synthetic claim",timeout:expected == .timeout ? 0.15 : 1.5)
                XCTFail("Unexpected result")
            } catch {
                XCTAssertEqual(error as? CodexReview.Failure,expected)
            }
            XCTAssertLessThan(-start.timeIntervalSinceNow,2)
        }
    }

    func testCancellationStopsChild() async throws {
        let child = process("/bin/sleep",["5"])
        let request = Task { try await CodexReview.invoke(child,prompt:"Synthetic claim") }
        for _ in 0..<100 where !child.isRunning { try await Task.sleep(for:.milliseconds(10)) }
        XCTAssertTrue(child.isRunning)
        request.cancel()
        do {
            _ = try await request.value
            XCTFail("Canceled result shown")
        } catch is CancellationError {}
        for _ in 0..<100 where child.isRunning { try await Task.sleep(for:.milliseconds(10)) }
        XCTAssertFalse(child.isRunning)
    }
}
