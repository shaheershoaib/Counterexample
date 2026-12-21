import XCTest
@testable import Engine

final class CodexReviewTests: XCTestCase {
    private let opening = """
    {"type":"thread.started","thread_id":"fixture"}
    {"type":"turn.started"}

    """
    private let answer = #"{"type":"item.completed","item":{"type":"agent_message","text":"The prototype shows the screen only."}}"#
    private let end = "\n" + #"{"type":"turn.completed","usage":{"input_tokens":20,"output_tokens":8}}"#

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
            "model":"sample","modelProvider":"openai","approvalPolicy":"never","isolatedDynamicTools":true,
            "instructionSources":[String](),"sandbox":["type":"readOnly","networkAccess":false] as [String:Any]]
        XCTAssertEqual(try LiveCodex.thread(metadata,model:"sample"),"test")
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
