import Foundation
import OSLog

public enum HostPlatform: String, Sendable, CaseIterable {
    case railway = "Railway", vercel = "Vercel"
}

public struct DeploymentInventory: Sendable {
    struct Service: Sendable {
        let name: String
        let status: String
        var volume = false
    }
    struct Project: Sendable {
        let provider: HostPlatform
        let name: String
        let team: String
        var environment = ""
        var services: [Service] = []
        var hasDeployment = false
        var link: URL?
        var key: String { [provider.rawValue,team,name].joined(separator:" / ") }
    }
    var rows: [Project] = []
    var coverage: [String] = []
    private typealias Object = [String:Any]
    typealias Run = (HostPlatform,[String]) throws -> Data

    public static func read(_ providers: Set<HostPlatform>, query: DeploymentDiscovery? = nil) async -> Self {
        let end = Date().addingTimeInterval(14)
        return await read(providers,query:query) { try command($0,$1,end:end) }
    }

    static func read(_ providers: Set<HostPlatform>, query: DeploymentDiscovery? = nil, run: @escaping Run) async -> Self {
        var result = Self()
        await withTaskGroup(of:Self.self) { group in
            for provider in providers {
                group.addTask {
                    let start = Date()
                    let batch = await load(provider,query:query,run:run)
                    Logger(subsystem:"local.counterexample.meetings",category:"inventory")
                        .notice("provider \(provider.rawValue,privacy:.public) rows \(batch.rows.count) ms \(Int(-start.timeIntervalSinceNow * 1000))")
                    return batch
                }
            }
            for await part in group {
                result.rows += part.rows
                result.coverage += part.coverage
            }
        }
        result.coverage.sort()
        result.rows.sort { ($0.key,$0.environment) < ($1.key,$1.environment) }
        return result
    }

    private static func command(_ provider: HostPlatform, _ args: [String], end: Date) throws -> Data {
        let process = Process(), output = Pipe()
        let binary = provider.rawValue.lowercased()
        guard let path = ["/opt/homebrew/bin/","/usr/local/bin/"].map({ $0 + binary })
            .first(where:FileManager.default.isExecutableFile), end.timeIntervalSinceNow > 0 else { throw URLError(.resourceUnavailable) }
        process.executableURL = URL(fileURLWithPath:path)
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        process.arguments = args
        process.environment = ["HOME":FileManager.default.homeDirectoryForCurrentUser.path,
                               "PATH":"/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin",
                               "CI":"1","VERCEL_TELEMETRY_DISABLED":"1"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try Task.checkCancellation()
        try process.run()
        let deadline = min(end,Date().addingTimeInterval(5))
        let handle = output.fileHandleForReading
        defer {
            try? handle.close()
            if process.isRunning { process.terminate() }
        }
        var data = Data()
        var descriptor = pollfd(fd:handle.fileDescriptor,events:Int16(POLLIN),revents:0)
        while Date() < deadline {
            try Task.checkCancellation()
            let ready = poll(&descriptor,1,60)
            guard ready >= 0 else { throw URLError(.cannotParseResponse) }
            if ready == 0 { continue }
            let chunk = handle.availableData
            if chunk.isEmpty {
                if !process.isRunning {
                    guard process.terminationStatus == 0 else { throw URLError(.userAuthenticationRequired) }
                    return data
                }
                Thread.sleep(forTimeInterval:0.01)
            }
            data.append(chunk)
            guard data.count <= 2_000_000 else { throw URLError(.dataLengthExceedsMaximum) }
        }
        throw URLError(.timedOut)
    }

    private struct Job {
        let project: Project
        let args: [String]
    }
    private static func slug(_ name: String) -> Bool {
        name.wholeMatch(of:#/[a-zA-Z0-9][a-zA-Z0-9_.-]{0,127}/#) != nil
    }

    private static func load(_ provider: HostPlatform, query: DeploymentDiscovery?, run: @escaping Run) async -> Self {
        var rows: [Project] = []
        var jobs: [Job] = []
        let label = provider.rawValue
        let json = ["--format","json","--non-interactive"]
        var partial = false
        func request(_ args: [String]) throws -> Any {
            try Task.checkCancellation()
            return try JSONSerialization.jsonObject(with:run(provider,args))
        }
        func nodes(_ row: Object, _ key: String) -> [Object] {
            ((row[key] as? Object)?["edges"] as? [Object] ?? []).compactMap { $0["node"] as? Object }
        }
        switch provider {
        case .railway:
            guard let list = try? request(["list","--json"]) as? [Object] else { return Self(coverage:["Railway unavailable"]) }
            partial = list.count > 100
            let ordered = list.prefix(100).map { entry in
                let names = nodes(entry,"services").compactMap { $0["name"] as? String }
                return (entry,query?.prioritizes(entry["name"] as? String ?? "",services:names) == true)
            }.sorted { $0.1 && !$1.1 }
            for (entry,_) in ordered where entry["deletedAt"] as? String == nil {
                guard let name = entry["name"] as? String, let id = entry["id"] as? String, UUID(uuidString:id) != nil else {
                    partial = true
                    continue
                }
                let team = (entry["workspace"] as? Object)?["name"] as? String ?? ""
                let project = Project(provider:.railway,name:name,team:team,link:URL(string:"https://railway.com/project/" + id))
                let count = jobs.count
                for env in nodes(entry,"environments") {
                    guard jobs.count < 6, env["canAccess"] as? Bool == true,
                          let target = env["id"] as? String, UUID(uuidString:target) != nil,
                          let title = env["name"] as? String else { partial = true; continue }
                    var row = project
                    row.environment = title
                    jobs.append(Job(project:row,args:["service","list","--project",id,"--environment",target,"--json"]))
                }
                if count == jobs.count { rows.append(project); partial = true }
            }
        case .vercel:
            guard let result = try? request(["teams","ls"] + json) as? Object, let teams = result["teams"] as? [Object] else {
                return Self(coverage:["Vercel unavailable"])
            }
            partial = teams.count > 3 || (result["pagination"] as? Object)?["next"] is NSNumber
            for team in teams.prefix(3) {
                guard let slug = team["slug"] as? String, Self.slug(slug) else { partial = true; continue }
                jobs.append(Job(project:Project(provider:.vercel,name:"",team:slug),
                                args:["project","ls","--scope",slug] + json))
            }
        }
        var left = 6
        while !jobs.isEmpty && left > 0 && !Task.isCancelled {
            let batch = Array(jobs.prefix(min(3,left)))
            jobs.removeFirst(batch.count)
            left -= batch.count
            await withTaskGroup(of:(Job,Any?).self) { group in
                for job in batch { group.addTask { (job,try? request(job.args)) } }
                for await (job,data) in group {
                    var row = job.project
                    if provider == .railway {
                        if let services = data as? [Object] {
                            for service in services.prefix(60) {
                                guard let name = service["name"] as? String else { partial = true; continue }
                                let status = service["status"] as? String ?? "unknown"
                                let stopped = service["deploymentStopped"] as? Bool == true
                                let volume = (service["volumes"] as? [Any])?.isEmpty == false
                                row.services.append(Service(name:name,status:stopped ? "stopped" : status,volume:volume))
                            }
                            if services.count > 60 { partial = true }
                        } else { partial = true }
                        rows.append(row)
                    } else if let page = data as? Object, let projects = page["projects"] as? [Object] {
                        for item in projects.prefix(50) {
                            guard let name = item["name"] as? String, slug(name) else { partial = true; continue }
                            rows.append(Project(provider:.vercel,name:name,team:row.team,
                                hasDeployment:(item["latestProductionUrl"] as? String)?.isEmpty == false,
                                link:URL(string:"https://vercel.com/\(row.team)/\(name)")))
                        }
                        if projects.count > 50 { partial = true }
                        if let next = (page["pagination"] as? Object)?["next"] as? NSNumber {
                            jobs.append(Job(project:row,args:["project","ls","--scope",row.team,"--next",next.stringValue] + json))
                        }
                    } else { partial = true }
                }
            }
        }
        let count = Set(rows.map(\.key)).count
        let state = partial || !jobs.isEmpty ? " (partial)" : ""
        return Self(rows:rows,coverage:["\(label) · \(count) project\(count == 1 ? "" : "s")\(state)"])
    }
}
