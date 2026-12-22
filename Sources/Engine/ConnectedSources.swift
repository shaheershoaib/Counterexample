import Foundation
import OSLog

// Each lookup gets a short-lived, read-only thread. No model turn, shell, or credentials.
private final class Reader {
    typealias Object = [String:Any]
    enum Failure: Error { case unavailable, invalid, deadline, permission }
    private let server = Process()
    private let input = Pipe(), output = Pipe()
    private var pending = Data()
    private var id = 0
    private var thread = ""
    private let timeout: DispatchWorkItem
    private let start = Date()
    private static let log = Logger(subsystem:"local.counterexample.meetings",category:"sources")

    init() throws {
        let paths = ["/opt/homebrew/bin/codex","/Applications/Codex.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex","/usr/local/bin/codex"]
        guard let path = paths.first(where: FileManager.default.isExecutableFile) else { throw Failure.unavailable }
        let work = FileManager.default.temporaryDirectory
        server.executableURL = URL(fileURLWithPath:path)
        server.currentDirectoryURL = work
        server.arguments = ["app-server"]
        server.environment = ["HOME":FileManager.default.homeDirectoryForCurrentUser.path,
                              "PATH":"/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
                              "TMPDIR":work.path, "LANG":"en_US.UTF-8"]
        server.standardInput = input
        server.standardOutput = output
        server.standardError = FileHandle.nullDevice
        timeout = DispatchWorkItem { [server] in
            if server.isRunning { server.terminate() }
        }
        try server.run()
        DispatchQueue.global().asyncAfter(deadline:.now()+15,execute:timeout)
        do {
            _ = try request("initialize",["clientInfo":["name":"counterexample","version":"0.2"],
                                            "capabilities":["experimentalApi":true]])
            try send(["method":"initialized","params":Object()])
            let started = try request("thread/start",["ephemeral":true,"sandbox":"read-only","cwd":work.path])
            guard let info = started["thread"] as? Object, let key = info["id"] as? String else { throw Failure.invalid }
            thread = key
        } catch { close(); throw error }
    }

    func close() {
        timeout.cancel()
        try? input.fileHandleForWriting.close()
        if server.isRunning { server.terminate() }
    }

    private func send(_ message: Object) throws {
        try input.fileHandleForWriting.write(contentsOf: JSONSerialization.data(withJSONObject:message) + Data([10]))
    }

    private func request(_ method: String, _ params: Object) throws -> Object {
        try Task.checkCancellation()
        id += 1
        try send(["id":id,"method":method,"params":params])
        var received = 0
        while Date().timeIntervalSince(start) < 15 {
            try Task.checkCancellation()
            guard let index = pending.firstIndex(of:10) else {
                let data = output.fileHandleForReading.availableData
                received += data.count
                guard !data.isEmpty, received < 8_000_000 else { throw Failure.unavailable }
                pending.append(data)
                continue
            }
            let line = pending.prefix(upTo:index)
            pending.removeSubrange(...index)
            guard let event = try JSONSerialization.jsonObject(with:line) as? Object else { throw Failure.invalid }
            if event["method"] != nil {
                if event["id"] != nil { throw Failure.permission }
                continue
            }
            guard event["id"] as? Int == id else { continue }
            guard let response = event["result"] as? Object else { throw Failure.unavailable }
            return response
        }
        throw Failure.deadline
    }

    enum Source: String {
        case calendar = "google_calendar.search_events"
        case slack = "slack.slack_search_public_and_private"
        case granola = "granola.search_meetings"
    }

    func read(_ source: Source, _ parameters: Object) throws -> Object {
        let began = Date()
        do {
            let result = try request("mcpServer/tool/call",["threadId":thread,"server":"codex_apps",
                                                           "tool":source.rawValue,"arguments":parameters])
            guard result["isError"] as? Bool != true else { throw Failure.unavailable }
            if let data = result["structuredContent"] as? Object { return data }
            if let list = result["content"] as? [Object], let text = list.first?["text"] as? String,
               let data = try JSONSerialization.jsonObject(with:Data(text.utf8)) as? Object { return data }
            throw Failure.invalid
        } catch {
            Self.log.notice("Read unavailable. Source \(source.rawValue,privacy:.public), elapsed ms \(Int(-began.timeIntervalSinceNow * 1000)), type \(String(describing:type(of:error)),privacy:.public)")
            throw error
        }
    }
}

public enum ConnectedSources {
    public struct Result {
        public var documents: [(String,String)] = []
        public var unavailable: [String] = []
    }

    static func events(_ items: [[String:Any]]) -> [Appointment] {
        let formatter = ISO8601DateFormatter()
        return items.compactMap { event in
            guard event["status"] as? String != "cancelled", event["my_response_status"] as? String != "declined",
                  event["transparency"] as? String != "transparent", event["start_date"] as? String == nil,
                  !["private","confidential"].contains(event["visibility"] as? String ?? ""),
                  (event["event_type"] as? String ?? "default") == "default",
                  let name = event["summary"] as? String, Appointment.visibleTitle(name),
                  let start = formatter.date(from:event["start"] as? String ?? ""),
                  let end = formatter.date(from:event["end"] as? String ?? "") else { return nil }
            let conference = (event["conference_data"] ?? event["conferenceData"]) as? [String:Any]
            let entries = (conference?["entry_points"] ?? conference?["entryPoints"]) as? [[String:Any]] ?? []
            var links = [event["hangout_link"],event["hangoutLink"]].compactMap { $0 as? String }
            for entry in entries.prefix(12) {
                if (entry["entry_point_type"] ?? entry["entryPointType"]) as? String == "video",
                   let uri = entry["uri"] as? String { links.append(uri) }
            }
            let updated = (event["updated"] as? String).flatMap {
                formatter.date(from:$0) ?? (try? Date.ISO8601FormatStyle(includingFractionalSeconds:true).parse($0))
            }
            return Appointment(title:name,start:start,end:end,notes:event["description"] as? String ?? "",
                               location:event["location"] as? String ?? "",calendarInvite:event["url"] as? String,
                               videoLinks:links,calendarUID:event["i_cal_uid"] as? String,modified:updated)
        }
    }

    public static func calendar(at date: Date, upcoming: Bool = false) throws -> [Appointment] {
        let client = try Reader()
        defer { client.close() }
        let format = ISO8601DateFormatter()
        let data = try client.read(.calendar,["time_min":format.string(from:date - (upcoming ? Appointment.joinGrace : 60)),
                                               "time_max":format.string(from:date.addingTimeInterval(upcoming ? 86400 : 120)),
                                               "max_results":upcoming ? 50 : 20])
        guard let list = data["events"] as? [[String:Any]] else { throw Reader.Failure.invalid }
        return events(list)
    }

    static func keyword(_ key: String) -> String? {
        guard key.range(of:"^[a-zA-Z][a-zA-Z0-9]{2,35}$",options:.regularExpression) != nil else { return nil }
        return key.lowercased()
    }

    static func slack(_ text: String, key: String, projects: [String] = []) -> [(String,String)] {
        text.components(separatedBy:"\n### ").prefix(10).compactMap { block in
            let lines = block.components(separatedBy:.newlines)
            guard let channel = lines.first(where: { $0.hasPrefix("Channel: #") })?.split(separator:" ").dropFirst().first,
                  MeetingContext.identifiers(in:String(channel),projects:projects + [key]) == [key],
                  let content = MeetingContext.excerpt(lines.filter { $0.hasPrefix("> ") }.map { String($0.dropFirst(2)) }.joined(separator:"\n"))
            else { return nil }
            return ("Slack \(channel)",String(content.prefix(1400)))
        }
    }

    static func pullRequests(_ items: [[String:Any]], key: String, projects: [String] = [], repositories: [String] = []) -> [(String,String)] {
        items.compactMap { item in
            guard let raw = (item["display_url"] ?? item["url"]) as? String,
                  let url = URL(string:raw), ["github.com","api.github.com"].contains(url.host ?? ""),
                  let index = url.pathComponents.lastIndex(where: { ["pull","pulls","issues"].contains($0) }), index >= 3,
                  let number = Int(url.lastPathComponent), let title = item["title"] as? String else { return nil }
            let repo = url.pathComponents[index-1]
            let identity = url.pathComponents[index-2] + "/" + repo
            guard MeetingContext.identifiers(in:repo,projects:projects + [key]) == [key],
                  repositories.isEmpty ? MeetingContext.identifiers(in:identity,projects:projects + [key]) == [key]
                    : repositories.contains(where: { $0.lowercased() == identity.lowercased() }),
                  let text = MeetingContext.excerpt(title + "\n" + (item["body"] as? String ?? "")) else { return nil }
            return ("GitHub \(repo) #\(number)",String(text.prefix(1200)))
        }
    }

    public static func unambiguous(_ paths: [String]) -> [String] {
        let byName = Dictionary(grouping:paths) { $0.lowercased().split(separator:"/").last }
        let unique = paths.filter { byName[$0.lowercased().split(separator:"/").last]?.count == 1 }
        let owners = Set(unique.compactMap { $0.lowercased().split(separator:"/").first })
        return owners.count == 1 ? Array(unique.prefix(4)) : []
    }

    public static func catalog() -> [String] {
        let records = github([]) ?? []
        return records.compactMap { $0["full_name"] as? String }
    }

    private static func github(_ repos: [String]) -> [[String:Any]]? {
        guard repos.count <= 4, repos.allSatisfy({ $0.wholeMatch(of: #/[A-Za-z0-9_-]+\/[A-Za-z0-9_][A-Za-z0-9_.-]+/#) != nil }) else { return nil }
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath:"/opt/homebrew/bin/gh")
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        process.environment = ["HOME":FileManager.default.homeDirectoryForCurrentUser.path,"GH_PROMPT_DISABLED":"1",
                               "GH_NO_UPDATE_NOTIFIER":"1","PATH":"/usr/bin:/bin:/opt/homebrew/bin"]
        let scope = repos.map { "repo:" + $0 }.joined(separator:"+")
        process.arguments = ["api","--hostname","github.com","search/issues?q=is:pr+" + scope + "&per_page=6&sort=updated",
                             "--jq",#"[.items[] | {title, display_url:.html_url, updated_at, body: (.body // "")[:900]}]"#]
        if repos.isEmpty {
            process.arguments = ["api","--hostname","github.com","user/repos?sort=pushed&per_page=100",
                                 "--jq","[.[] | select(.archived==false and .fork==false) | {full_name}]"]
        }
        process.standardOutput = output
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let deadline = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline:.now()+5,execute:deadline)
        defer { deadline.cancel() }
        let bytes = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return (try? JSONSerialization.jsonObject(with:bytes)) as? [[String:Any]]
    }

    public static func research(key: String, before date: Date, repositories: [String] = [], projects: [String] = []) throws -> Result {
        guard let safe = keyword(key) else { throw Reader.Failure.invalid }
        let client = try Reader()
        defer { client.close() }
        var result = Result()
        let format = ISO8601DateFormatter()
        if let data = try? client.read(.slack,["keywords":[safe],"limit":9,"only_my_channels":true,
                                               "channel_types":"public_channel,private_channel",
                                               "before":String(Int(date.timeIntervalSince1970)),
                                               "include_context":false,"sort":"timestamp"]),
           let raw = data["results"] as? String {
            result.documents += slack(raw,key:safe,projects:projects).prefix(4)
        } else { result.unavailable.append("Slack") }
        try Task.checkCancellation()
        if !repositories.isEmpty, let issues = github(repositories) {
            result.documents += pullRequests(issues.filter { item in
                guard let updated = item["updated_at"] as? String, let time = format.date(from:updated) else { return false }
                return time < date
            },key:safe,projects:projects,repositories:repositories).prefix(4)
        } else { result.unavailable.append("GitHub") }
        if let data = try? client.read(.calendar,["query":safe,"time_min":format.string(from:date.addingTimeInterval(-30*86400)),
                                                  "time_max":format.string(from:date),"max_results":30]),
           let list = data["events"] as? [[String:Any]] {
            let notes = events(list).filter { $0.end < date }.map { ($0.title,$0.start,$0.notes) }
            result.documents += MeetingContext.prior(notes,project:safe,projects:Array(Set(projects.compactMap(MeetingContext.key) + [safe])),before:date).map { ("Calendar · " + $0.0,$0.1) }
        } else { result.unavailable.append("Calendar") }
        if let data = try? client.read(.granola,["query":safe]), let meetings = data["meetings"] as? [[String:Any]] {
            let notes = meetings.compactMap { item -> (String,Date,String)? in
                guard let name = item["title"] as? String, let stamp = item["created_at"] as? String,
                      let time = format.date(from:stamp), let text = (item["summary"] ?? item["snippet"]) as? String else { return nil }
                return (name,time,text)
            }
            result.documents += MeetingContext.prior(notes,project:safe,projects:Array(Set(projects.compactMap(MeetingContext.key) + [safe])),before:date).map { ("Granola " + $0.0,$0.1) }
        } else { result.unavailable.append("Granola") }
        return result
    }
}
