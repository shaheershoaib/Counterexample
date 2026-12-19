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
        enum Risk { case dependency, rollback }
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
            }
            return Assessment(verdict:.accept,reason:"The team reports that the move was tested and no changes were lost when they switched back. I have no further concern on that evidence.",question:"")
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
        let environments = list(candidates.map(\.environment).filter { !$0.isEmpty })
        var notes: [String] = []
        if workloads.contains(where:\.volume) { notes.append("Railway lists attached storage volumes. Check what the app needs to keep.") }
        if !environments.isEmpty { notes.append("Railway environments: \(environments). The labels alone can't tell us which one customers use.") }
        if toCloudflare { notes.append("The inventory doesn't tell us whether Cloudflare can run this app.") }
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
        let destination = toCloudflare ? "Cloudflare" : "the new site"
        let partial = coverage.isEmpty || coverage.contains { $0.contains("partial") || $0.contains("unavailable") }
        let retained = text.matches(of:#/ (?:(?:keep|keeping|leave|leaving|retain|retaining) (?:the )?(\w+)|(\w+) (?:stay|stays|remain|remains|will stay)) on railway /#)
            .compactMap { ($0.1 ?? $0.2).map(String.init) }
        // A service list shows possible storage, not which app uses it or what it writes.
        for row in rows where row.provider == .railway {
            let source = [row.name,row.environment].filter { !$0.isEmpty }.joined(separator:" / ")
            func database(_ service: DeploymentInventory.Service) -> Bool {
                service.name.range(of:#"(?i)(^|[-_. ])(postgres(ql)?|mysql|redis|mongodb)([-_. ]|$)"#,options:.regularExpression) != nil
            }
            let moving = row.services.filter {
                !retained.contains($0.name.lowercased()) && !(retained.contains("database") && database($0))
            }
            if let store = moving.first(where:database) ?? moving.first(where:\.volume) {
                let evidence = "\(source) lists \(store.name)" + (store.volume ? " with an attached volume." : ".")
                let rollback = Assessment(risk:.rollback,verdict:.challenge,
                    reason:"\(evidence) If the move involves copying data, switching back to an older copy could undo changes customers just made.",
                    question:"If we switch back, how do we keep the changes people made on \(destination)?")
                guard toCloudflare else { return [rollback] }
                let dependency = Assessment(risk:.dependency,verdict:.challenge,
                    reason:"\(evidence) If the app still needs data there, moving it to Cloudflare could leave us paying for Railway too.",
                    question:"With Railway blocked in a test, can we save a change on Cloudflare and see it when we reopen the app?")
                return [dependency,rollback]
            }
        }
        guard !partial, rows.allSatisfy({ $0.provider == .railway ? !$0.services.isEmpty : $0.hasDeployment }) else { return [missing] }
        return [Assessment(verdict:.accept,reason:"I see no reason here to oppose the move. The service list alone can't tell us whether the app will work after it moves.",question:"")]
    }
}
