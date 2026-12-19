import Foundation

/// A shared name suggests a deployment to inspect. It never authorizes access to meeting history.
public struct DeploymentDiscovery: Sendable {
    public struct Fact: Sendable {
        public let name: String
        public let source: String
        public let detail: String
        public let link: URL?
    }
    public struct Assessment: Sendable {
        public enum Verdict: String, Sendable {
            case challenge = "Worth challenging"
            case accept = "No material objection"
            case unknown = "Not enough evidence"
            case inquiry = "Question to ask"
        }
        enum Risk { case dependency, rollback, retry }
        var risk: Risk? = nil
        public let verdict: Verdict
        public let reason: String
        public let question: String
    }
    public struct Report: Sendable {
        public let assessment: Assessment
        public let alternatives: [Assessment]
        public var question: String { assessment.question }

        public func judged(choice: String, quote: String, claim: String) -> Assessment {
            let options = [assessment] + alternatives
            guard assessment.verdict == .challenge else { return assessment }
            if let index = ["A","B","C"].firstIndex(of:choice), options.indices.contains(index) {
                return options[index]
            }
            // A model can stand down only on evidence in the speaker's actual claim.
            let proof = quote.trimmingCharacters(in:.whitespacesAndNewlines.union(CharacterSet(charactersIn:"\"")))
            let lower = proof.lowercased()
            let statement = claim.lowercased()
            guard choice == "PASS", (15...540).contains(proof.count), claim.contains(proof),
                  !Coach.uncertain(lower), !lower.contains("?"),
                  !Coach.contradictsRehearsal(statement),
                  ["tested","verified","rehearsed","passed"].contains(where:lower.contains) else { return assessment }
            for option in options {
                if option.risk == .dependency && !(lower.contains("railway") && ["blocked","disabled","disconnected","offline"].contains(where:lower.contains)) { return option }
                if option.risk == .rollback && !Coach.preservedWrites(lower) { return option }
                if option.risk == .retry && !lower.contains(#/\b(no duplicates?|without (?:losing writes or )?duplicat(?:ing|es)|idempotent)\b/#) { return option }
            }
            return Assessment(verdict:.accept,reason:"The reported rehearsal addresses the failure cases visible here. I would accept this plan on that evidence.",question:"")
        }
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
        // A retained backend may share a project name with the frontend being moved.
        let retained = migration && text.contains(#/ (?:frontends?|ui|websites?) /#) &&
            text.contains(#/ (?:(?:keep|keeping|leave|leaving|retain|retaining) (?:the )?backends?|backends?(?: and \w+)? (?:stay|stays|remain|remains|will stay)) on railway /#)
        let candidates = duplicates ? [] : found.filter { !retained || $0.provider != .railway }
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
        var notes: [String] = []
        if !storage.isEmpty {
            notes.append("Stateful services: \(storage). Identify data owners, backup and rollback requirements before moving traffic.")
        }
        if workloads.contains(where:\.volume) { notes.append("Railway reports attached volumes. Verify what must persist across deployments.") }
        if !workers.isEmpty { notes.append("Check how \(workers) run, authenticate and reach their dependencies outside the web request path.") }
        if !environments.isEmpty { notes.append("Railway environments: \(environments). A label or successful deploy does not establish which system serves customers.") }
        if toCloudflare { notes.append("Cloudflare is the requested destination. Target capacity and compatibility have not been checked.") }
        let choices = assessments(candidates,coverage:inventory.coverage)
        return Report(assessment:choices[0],alternatives:Array(choices.dropFirst()),basis:basis,matches:candidates.map(fact),other:others.map(fact),
                      notes:notes,coverage:inventory.coverage,projectCount:count)
    }

    private func assessments(_ rows: [DeploymentInventory.Project], coverage: [String]) -> [Assessment] {
        let missing = Assessment(verdict:.unknown,reason:"I couldn't establish the current deployment from these sources. There's no basis for a recommendation yet.",question:"")
        guard !rows.isEmpty else { return [missing] }
        if !migration {
            let names = Set(rows.map(\.name)).sorted().prefix(4).joined(separator:", ")
            return [Assessment(verdict:.inquiry,reason:"",question:"Which live domains route to \(names), and which of these deployments are only for testing?")]
        }
        let destination = toCloudflare ? "Cloudflare" : "the new deployment"
        let partial = coverage.isEmpty || coverage.contains { $0.contains("partial") || $0.contains("unavailable") }
        var dependencies: [Assessment] = [], rollbacks: [Assessment] = [], jobs: [Assessment] = []
        var combined: Assessment?
        // A job in one environment cannot establish a write path into another project's store.
        for row in rows where row.provider == .railway {
            let source = [row.name,row.environment].filter { !$0.isEmpty }.joined(separator:" / ")
            let job = row.services.first { $0.name.range(of:#"(?i)(^|[-_. ])(loader|worker|cron|queue|job|scheduler)([-_. ]|$)"#,options:.regularExpression) != nil }?.name
            let db = row.services.first { service in
                service.name.range(of:#"(?i)(^|[-_. ])(postgres(ql)?|mysql|redis|mongodb)([-_. ]|$)"#,options:.regularExpression) != nil
            }
            if let store = db ?? row.services.first(where:\.volume) {
                let evidence = "\(source) lists \(store.name)" + (store.volume ? " with an attached volume." : ".")
                if toCloudflare {
                    let check = job.map { "run \($0) and " } ?? ""
                    let write = db == nil ? "a file saved by \(store.name) after a restart" : "a fresh \(store.name) write"
                    dependencies.append(Assessment(risk:.dependency,verdict:.challenge,
                        reason:"\(evidence) A working Cloudflare demo could still be using the original Railway storage. I'd test independence before shutting Railway down.",
                        question:"With Railway blocked in staging, can we \(check)read back \(write) through Cloudflare?"))
                    if job != nil && db != nil && combined == nil { combined = dependencies.last }
                }
                rollbacks.append(Assessment(risk:.rollback,verdict:.challenge,
                    reason:"\(evidence) Switching traffic back to the old app could strand changes made after the data was copied.",
                    question:"If we roll back after \(destination) accepts a write, how do we keep that change in \(store.name)?"))
            }
            if let job {
                jobs.append(Assessment(risk:.retry,verdict:.challenge,
                    reason:"\(source) lists \(job). If both deployments pick up the same work during cutover, one item could be processed twice.",
                    question:"If \(job) retries a partly completed run on \(destination), what prevents a duplicate update?"))
            }
        }
        if !dependencies.isEmpty || !rollbacks.isEmpty || !jobs.isEmpty {
            return [combined ?? dependencies.first,rollbacks.first,jobs.first].compactMap { $0 }
        }
        guard !partial, rows.allSatisfy({ $0.provider == .railway ? !$0.services.isEmpty : $0.hasDeployment }) else { return [missing] }
        return [Assessment(verdict:.accept,reason:"The matched deployments show no concrete conflict with the proposed move. This inventory alone can't establish runtime compatibility.",question:"")]
    }
}
