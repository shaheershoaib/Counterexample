import Foundation

/// A shared name suggests a deployment to inspect. It never authorizes access to meeting history.
public struct DeploymentDiscovery: Sendable {
    public struct Fact: Sendable {
        public let name: String
        public let source: String
        public let detail: String
        public let link: URL?
    }
    public struct Report: Sendable {
        public let question: String
        public let basis: String
        public let matches: [Fact]
        public let other: [Fact]
        public let notes: [String]
        public let coverage: [String]
        public let projectCount: Int
    }

    public let providers: Set<HostPlatform>
    private let text: String
    private let catalog: [String]
    private let manual: String?
    private let migration: Bool
    private let toCloudflare: Bool
    private static let generic: Set<String> = [
        "frontend","frontends","backend","backends","database","projects","railway","vercel","cloudflare",
        "sandbox","api","production","preview","deploy","postgres","mysql","redis","loader","worker",
        "prototype","staging","data","site","rest","spa","server","admin","prod","move","migrate","tools"
    ]

    private static func normalized(_ value: String) -> String {
        value.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator:" ")
    }

    public init?(_ claim: String, projects: [String], manual: String? = nil) {
        text = " " + Self.normalized(claim) + " "
        let words = Set(text.split(separator:" ").map(String.init))
        let hosts = HostPlatform.allCases.filter { words.contains($0.rawValue.lowercased()) }
        migration = !words.isDisjoint(with:["move","moves","moved","moving","migrate","migrated","migration","migrating","transfer","switch","port","relocate","shift","cutover"])
        let deployment = !words.isDisjoint(with:["deployed","deploying","deployments","deployment","deploy","workloads"])
        let infrastructure = !words.isDisjoint(with:["cloudflare","frontend","frontends","backend","backends","servers","infrastructure"])
        let technical = infrastructure || !words.isDisjoint(with:["project","projects","api","service","services","app","apps","database","website","domains","frontend","backend","site","runs","running"])
        let hosting = !words.isDisjoint(with:["hosting","hosted"]) && technical
        if hosts == [.railway] && !technical && !deployment && !migration {
            guard claim.contains("Railway") || !MeetingContext.identifiers(in:claim,projects:projects).isEmpty else { return nil }
        }
        guard !hosts.isEmpty || deployment || hosting || (migration && infrastructure) else { return nil }
        providers = hosts.isEmpty ? Set(HostPlatform.allCases) : Set(hosts)
        self.manual = manual?.lowercased()
        catalog = projects
        toCloudflare = migration && [" to cloudflare "," into cloudflare "," onto cloudflare "].contains(where:text.contains)
    }

    private func family(_ name: String) -> String? {
        guard let key = MeetingContext.key(for:name), !Self.generic.contains(key) else { return nil }
        return key
    }

    private func named(_ name: String) -> Bool {
        let label = Self.normalized(name)
        return MeetingContext.key(for:name) != nil && !Self.generic.contains(label) && text.contains(" " + label + " ")
    }

    func prioritizes(_ project: String, services: [String]) -> Bool {
        if let manual { return project.lowercased() == manual }
        return named(project) || family(project).map(named) == true || services.contains(where:named)
    }

    public func report(_ inventory: DeploymentInventory) -> Report {
        typealias Project = DeploymentInventory.Project
        let rows = inventory.rows.filter { providers.contains($0.provider) }
        let known = catalog + rows.map(\.name)
        let keys = Set(known.compactMap(family).filter(named))
        let labels = Set(known.filter(named).map { $0.lowercased() })
        let services = rows.filter { $0.services.contains { named($0.name) } }
        let selected = keys.union(services.compactMap { family($0.name) })
        // An unknown named subject must not inherit every visible project's infrastructure.
        let subject = text.firstMatch(of:#/ (?:project|move|moving|migrate|migrating|transfer|shift) (.+?) (?:from|to|into|on|off) /#)
        let broad: Set<String> = ["all","everything","it","us","our","this","these","them","the","and","or","both","every","their",
                                  "websites","website","apps","applications","application","sites","workloads","services","systems",
                                  "environment","environments","infrastructure","servers","databases","deployments","code","hosting"]
        let unknown = subject?.1.split(separator:" ").contains { word in
            !broad.contains(String(word)) && family(String(word)) != nil
        } ?? false
        let explicit = unknown || manual != nil || !labels.isEmpty || !selected.isEmpty || !services.isEmpty
        let repeated = Set(rows.filter { $0.provider == .railway }.compactMap { family($0.name) })
            .intersection(rows.filter { $0.provider == .vercel }.compactMap { family($0.name) })
        func matches(_ row: Project) -> Bool {
            if let manual { return row.name.lowercased() == manual }
            if explicit {
                return labels.contains(row.name.lowercased()) || services.contains { $0.key == row.key }
                    || family(row.name).map(selected.contains) == true
            }
            return repeated.isEmpty || family(row.name).map(repeated.contains) == true
        }
        let found = rows.filter(matches)
        let duplicates = manual != nil && Dictionary(grouping:found,by:\.provider).values.contains { Set($0.map(\.key)).count > 1 }
        let candidates = duplicates ? [] : found
        let others = explicit ? [] : rows.filter { !matches($0) }
        let count = Set(candidates.map(\.key)).count
        let basis: String
        if duplicates {
            basis = "This project name appears in multiple hosting accounts. Confirm the team before using its evidence."
        } else if candidates.isEmpty {
            basis = "No matching deployments confirmed. Check the scopes and source coverage below."
        } else if explicit {
            basis = manual == nil ? "Matched names and services in the claim. Related names may belong to different teams." : "Filtered by the selected project name. Confirm the owner below."
        } else if !repeated.isEmpty {
            basis = "Names shared across providers: " + repeated.sorted().joined(separator:", ") + ". Confirm which belong together."
        } else {
            basis = "No known project name matched. Confirm which visible projects belong in scope."
        }
        func fact(_ item: Project) -> Fact {
            let source = [item.provider.rawValue,item.team,item.environment].filter { !$0.isEmpty }.joined(separator:" · ")
            let detail: String
            if item.provider == .railway {
                detail = item.services.isEmpty ? "No service status returned" : item.services.map {
                    "\($0.name) (\($0.status.lowercased())" + ($0.volume ? ", volume)" : ")")
                }.joined(separator:" · ")
            } else {
                detail = item.hasDeployment ? "Production URL listed" : "No production URL listed"
            }
            return Fact(name:item.name,source:source,detail:detail,link:item.link)
        }
        let workloads = candidates.flatMap(\.services)
        func list(_ values: [String]) -> String { Set(values).sorted().prefix(4).joined(separator:", ") }
        let storage = list(workloads.compactMap { service -> String? in
            if let db = ["Postgres","MySQL","Redis","MongoDB"].first(where:{ service.name.localizedCaseInsensitiveContains($0) }) { return db }
            return service.volume ? service.name : nil
        })
        let workers = list(workloads.map(\.name).filter { $0.range(of:#"(?i)loader|worker|cron|queue|job|mcp"#,options:.regularExpression) != nil })
        let environments = list(candidates.map(\.environment).filter { !$0.isEmpty })
        let target = toCloudflare ? " to Cloudflare" : ""
        var notes: [String] = []
        if !storage.isEmpty {
            notes.append("Stateful services: \(storage). Identify data owners, backup and rollback requirements before moving traffic.")
        }
        if workloads.contains(where:\.volume) { notes.append("Railway reports attached volumes. Verify what must persist across deployments.") }
        if !workers.isEmpty { notes.append("Check how \(workers) run, authenticate and reach their dependencies outside the web request path.") }
        if !environments.isEmpty { notes.append("Railway environments: \(environments). A label or successful deploy does not establish which system serves customers.") }
        if toCloudflare { notes.append("Cloudflare is the requested destination. Target capacity and compatibility have not been checked.") }
        let question: String
        if candidates.isEmpty {
            question = "Which project and environment should we use to verify the current deployment\(migration ? " before moving it" : "")?"
        } else if migration && (!storage.isEmpty || !workers.isEmpty) {
            let extras = [storage,workers].flatMap { $0.components(separatedBy:", ") }.filter { !$0.isEmpty }
            let names = ListFormatter.localizedString(byJoining:extras)
            question = "Should \(names) move\(target) with the application code, or stay on Railway?"
        } else if migration {
            let examples = list(candidates.map(\.name))
            question = "Which environments for \(examples) are in the move\(target), and what must stay available for rollback?"
        } else {
            let names = list(candidates.map(\.name))
            question = "Which live domains route to \(names), and which of these deployments are only for testing?"
        }
        return Report(question:question,basis:basis,matches:candidates.map(fact),other:others.map(fact),
                      notes:notes,coverage:inventory.coverage,projectCount:count)
    }
}
