import Foundation

public enum Mode: String, CaseIterable { case demo = "Demo", discovery = "Discovery" }
public struct Passage: Identifiable, Equatable {
    public let id = UUID()
    public let source: String
    public let line: Int
    public let text: String
    public internal(set) var meetingID: UUID? = nil
    public internal(set) var turnID: UUID? = nil
}
public struct Cue: Identifiable {
    public let id = UUID()
    public let kind: String
    public let question: String
    public let hits: [Passage]
    public let trigger: String

    public var assumption: String {
        switch kind {
        case "Possible change": return "The earlier decision and the current plan refer to the same scope."
        case "Open issue": return "The earlier blocker has been resolved."
        case "Prior decision", "Earlier decision": return "The original agreement still applies."
        case "Field mapping": return "The displayed value comes from the intended source field."
        case "Prototype estimate": return "The estimate covers the same data, permissions and integrations as the live workflow."
        case "Follow-up": return "The answer covers the remaining steps needed to deliver the change."
        case "Hosting migration": return "The target can run every workload and preserve the data the application relies on."
        case "Count check": return "Both figures count the same records over the same period."
        case "Commitment": return "The people and dependencies needed to deliver are ready."
        case "Exception": return "The rule holds even for unusual cases."
        case "Visibility": return "Everyone covered by this rule should have the same access."
        case "Scope": return "The proposed change is necessary to solve the underlying problem."
        case "Discovery": return "The usual process also works when something goes wrong."
        default: return "The example is representative and the expected outcome is clear."
        }
    }
}
public struct Coach {
    public private(set) var items: [Passage] = []
    public init() {}
    private var terms: [Set<String>] = []
    private var frequency: [String: Int] = [:]
    private static let common = Set("the and about you your have that there this those what how can for was are why our not one all any may these like same some sure comes from they does which would will their should did just could right wrong into using use look looks has with when were every most more been where over already myself actually than then really think data each only".split(separator: " ").map(String.init))

    static func tokens(_ text: String) -> Set<String> {
        let words = text.replacingOccurrences(of: "([a-z])([A-Z])", with: "$1 $2", options: .regularExpression)
            .lowercased().split { !$0.isLetter && !$0.isNumber }
        var result = Set<String>()
        for word in words {
            let s = String(word)
            guard (s.count > 2 || Int(s) != nil) && !common.contains(s) else { continue }
            if s.count > 4 && s.hasSuffix("s") && !s.hasSuffix("ss") {
                result.insert(String(s.dropLast()))
            } else { result.insert(s) }
        }
        return result
    }

    public mutating func add(_ text: String, source: String) {
        for (i, raw) in text.components(separatedBy: "\n").enumerated() {
            let line = String(raw.trimmingCharacters(in: .whitespacesAndNewlines).prefix(640))
            let keys = Self.tokens(line)
            guard !keys.isEmpty else { continue }
            items.append(Passage(source: source, line: i + 1, text: line))
            terms.append(keys)
            for key in keys { frequency[key, default: 0] += 1 }
        }
    }

    public mutating func addTranscript(_ record: Conversation) {
        let day = record.started.formatted(date:.abbreviated,time:.omitted)
        for (index,turn) in record.turns.enumerated().suffix(150) where turn.speaker != .replay {
            let words = Self.tokens(turn.text)
            guard !words.isEmpty else { continue }
            let source = "\(day) · \(record.title) · \(turn.label(record.names))"
            items.append(Passage(source:source,line:index+1,text:String(turn.text.prefix(640)),meetingID:record.id,turnID:turn.id))
            terms.append(words)
            for key in words { frequency[key,default:0] += 1 }
        }
    }

    func rank(_ text: String, prior: [String]) -> [Passage] {
        let keys = Self.tokens(text)
        let context = Self.tokens(prior.suffix(2).joined(separator: " ")).subtracting(keys)
        var scores: [(index: Int, score: Double)] = []
        for (i, set) in terms.enumerated() {
            let direct = keys.intersection(set)
            let background = context.intersection(set)
            guard !direct.isEmpty || background.count >= 2 else { continue }
            func weight(_ term: String) -> Double {
                1 + log(Double(items.count + 1) / Double((frequency[term] ?? 0) + 1))
            }
            let score = direct.reduce(0) { $0 + weight($1) } + 0.30 * background.reduce(0) { $0 + weight($1) }
            scores.append((i, score))
        }
        scores.sort { $0.score == $1.score ? $0.index < $1.index : $0.score > $1.score }
        var result: [Passage] = []
        for pair in scores {
            let hit = items[pair.index]
            if !result.contains(where: { $0.text == hit.text }) { result.append(hit) }
            if result.count == 3 { break }
        }
        return result
    }

    public struct Reply: Sendable {
        public let reason: String
        public let question: String?
        public let resolved: Bool
        public init(_ reason: String, question: String? = nil, resolved: Bool = false) {
            self.reason = reason
            self.question = question
            self.resolved = resolved
        }
    }

    static func repeats(_ text: String, question: String) -> Bool {
        let incoming = tokens(text), expected = tokens(question)
        guard !expected.isEmpty else { return false }
        if incoming == expected { return true }
        let common = incoming.intersection(expected).count
        return (text.contains("?") || text.lowercased().contains("asked")) &&
            common >= 3 && common * 4 >= 3 * max(expected.count,incoming.count)
    }

    public static func canUse(_ result: Reply, for exchange: Meeting.Exchange) -> Bool {
        guard !exchange.resolved else { return result.resolved && result.question == nil }
        if result.resolved, let text = exchange.reply?.lowercased(),
           uncertain(text) || exchange.kind == "Hosting migration" { return false }
        if exchange.kind == "Prototype estimate" {
            // A claim about the environment alone cannot establish production parity.
            if result.resolved {
                return DeliveryEvidence(exchange).complete
            }
            guard let question = result.question?.lowercased() else { return false }
            // Preserve a narrower check when the answer has already established API reuse.
            if let remaining = reply(to:exchange).question?.lowercased() {
                func topics(_ text: String) -> Set<String> {
                    let words = text.replacingOccurrences(of:"pipeline",with:"ci").split { !$0.isLetter }
                    return Set(words.map(String.init)).intersection(["permissions","permission","ci","record"])
                }
                let pending = topics(remaining)
                if !pending.isEmpty && pending.isDisjoint(with:topics(question)) { return false }
            }
            let reasoning = (result.reason + " " + question).lowercased()
            guard ["endpoint","api","permission","ci ","pipeline","test","validation","save","field"].contains(where:question.contains),
                  ["api","endpoint","backend"].contains(where:reasoning.contains),
                  reasoning.range(of:#"\bci\b|pipeline"#,options:.regularExpression) != nil else { return false }
        }
        return true
    }

    static func uncertain(_ text: String) -> Bool {
        text.range(of:#"\b(not|never|no real|skipped|skip|need to|without testing|failed|failing|pending|incomplete|still running|would|might|could|if|will|plan|mock(ed)?|untested|cannot|\w+n['’]t)\b"#,options:.regularExpression) != nil
    }

    // Keep each check's latest evidence independent of the others. In particular, never
    // borrow "passed" from a CI clause as proof that permissions or data were tested.
    private struct DeliveryEvidence {
        var api = false, permissions = false, records = false, ci = false
        var dataChecked: Bool { permissions && records }
        var complete: Bool { api && dataChecked && ci }

        init(_ exchange: Meeting.Exchange) {
            let replies = exchange.previous.filter { $0.hasPrefix("Reply: ") } + [exchange.reply ?? ""]
            for reply in replies {
                let clauses = reply.lowercased().replacing(#/\b(?:but|however|although|yet|except|whereas)\b|[.!?;]|\band (?=(?:the )?(?:ci|pipeline)\b)/#,with:"\n")
                for part in clauses.split(separator:"\n") {
                    let line = String(part)
                    let positive = !Coach.uncertain(line)
                    if line.contains(#/\b(ci|pipeline)\b/#) {
                        ci = positive && line.contains(#/\b(?:(?:ci|pipeline) (?:has |is |went |was )?(?:passed|green|succeeded)|(?:passed|green) (?:ci|pipeline))\b/#)
                    }
                    let tested = positive && line.contains(#/\b(tested|validated|verified|exercised)\b/#)
                    if line.contains(#/\b(?:existing|production|real|same|live) (?:api|endpoint|save|workflow|path)\b/#) {
                        api = tested || (positive && line.contains(#/\b(used|using|supports|works|worked|reused)\b/#))
                    }
                    if line.contains("permission") { permissions = tested }
                    if line.contains("existing record") { records = tested }
                }
            }
        }
    }

    static func preservedWrites(_ text: String) -> Bool {
        text.contains(#/\broll(?:back| back|ed back)\b/#) &&
            text.contains(#/\b(?:(?:without losing|no lost|preserved|kept|retained) (?:all |new )*writes|writes survived)\b/#) &&
            !contradictsRehearsal(text)
    }

    static func contradictsRehearsal(_ text: String) -> Bool {
        let report = text.replacingOccurrences(of:"no lost writes",with:"")
        return report.contains(#/\b(?:failed|failing|untested|not tested|non[ -]?idempotent|duplicated|lost|loss|missing)\b/#)
    }

    static func reply(to exchange: Meeting.Exchange) -> Reply {
        let lower = (exchange.reply ?? "").lowercased()
        if exchange.kind == "Prototype estimate" {
            if !uncertain(lower) && ["only estimating the ui","estimate is ui only","only estimating frontend"].contains(where:lower.contains) {
                return Reply("That narrows the estimate to UI work. It no longer promises the same time to ship.",resolved:true)
            }
            let evidence = DeliveryEvidence(exchange)
            if evidence.api {
                if evidence.complete && !uncertain(lower) {
                    return Reply("The team reports the production path and CI passed. That supports this estimate for the change tested.",resolved:true)
                }
                if evidence.dataChecked {
                    return Reply("That covers the production data path. The estimate still depends on whether CI found any regressions.",
                                 question:"Did the production app's CI pass for this change?")
                }
                if evidence.ci {
                    return Reply("Reusing the API and passing CI reduces the risk. A real record might still fail validation.",
                                 question:"Did the save work for an existing record with a normal user's permissions?")
                }
                return Reply("Reusing the API makes the estimate more plausible. Validation, permissions and CI can still affect delivery.",
                             question:"Has that change passed the production app's permission checks and CI?")
            }
            return Reply("The prototype shows how fast the UI changed. If a field needs a new endpoint, backend validation, permission checks and CI could add time.",
                         question:"Can we trace one changed field through the production API to see if the existing endpoint can save it?")
        }
        if exchange.kind == "Hosting migration" {
            if !uncertain(lower) && lower.contains("tested") && preservedWrites(lower) {
                return Reply("The reported rollback test addresses the concern about losing new writes.",resolved:true)
            }
            return Reply("The open question is whether new writes survive the switch back.")
        }
        if !uncertain(lower) && ["that answers","we resolved","already confirmed","we confirmed","issue is resolved"].contains(where:lower.contains) {
            return Reply("The speaker reports this was addressed. No further question for now.",resolved:true)
        }
        return Reply("I've kept this reply with the original claim. No new objection yet.")
    }

    public func suggest(_ text: String, prior: [String] = [], mode: Mode = .demo, force: Bool = false) -> Cue? {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = input.lowercased().replacingOccurrences(of: "’", with: "'")
        guard !lower.isEmpty else { return nil }
        func has(_ words: String...) -> Bool { words.contains { lower.contains($0) } }
        if !force && (lower.count < 10 || has("already confirmed", "we resolved", "we verified", "i did confirm", "that answers", "never mind")) { return nil }
        let disputed = has("wrong", "are we sure", "missing", "should be", "shouldn't", "not right", "doesn't", "isn't", "don't think", "incorrect", "why ", "different", "expected", "looks off", "that's off", "too high", "too low", "off by", "should have", "seems high", "is that correct", "not what", "not how", "never", "we agreed")
        let kind: String, question: String
        let context = (prior.suffix(2) + [lower]).joined(separator:" ").lowercased()
        let prototype = ["prototype","mockup","mock data","proof of concept","demo build"].contains(where:context.contains)
        let estimate = has("hour","minutes","days","estimate","quick","easy","simple","effort","same time","how long")
        let moving = has("move ","moved ","moving ","migrat","switch ","transfer ","cutover","porting ")
        if prototype && estimate {
            kind = "Prototype estimate"
            question = "Did those hours include the production API, permissions and CI checks, or just the prototype UI?"
        } else if moving && has("cloudflare","railway","vercel","hosting","frontend","backend","infrastructure","deployments") {
            kind = "Hosting migration"
            question = "If we roll back after the new deployment accepts its first write, how do we keep that change?"
        } else if has("we agreed", "didn't we", "thought we", "previously", "last time", "out of scope") {
            kind = "Prior decision"
            question = "Which decision should we treat as current, and what changed since the last review?"
        } else if has("field", "pulling", "mapped", "mapping", "column", "import", "sync", "coming from", "sourced", "filled in") && (disputed || has("pulling", "mapped", "which ", "filled in", "coming from") || force) {
            kind = "Field mapping"
            let matches = rank(input, prior: prior)
            let combined = matches.contains { hit in
                let rule = hit.text.lowercased()
                return (rule.contains("email or phone") || rule.contains("phone or email"))
                    && (rule.contains("missing") || rule.contains("incomplete"))
            }
            if combined && has("phone", "email", "number") {
                question = "Can we open one flagged record and see whether the phone, the email or both triggered the warning?"
            } else {
                question = "Can we trace one example back to the source and compare the field we used with the one you expected?"
            }
            return Cue(kind: kind, question: question, hits: matches, trigger: input)
        } else if (has("total", "count", "how many", "number", "revenue", "percentage", "amount", "rate") || lower.contains(where: \.isNumber)) && (disputed || force || has("only ", "all ", "about ")) {
            kind = "Count check"
            question = "Which records are included in that figure, and are we comparing the same dates and filters?"
        } else if has("always", "every ", "never", "automatically", "without exception", "everyone", "all of our", "only if") {
            kind = "Exception"
            question = "Can you walk me through the last time someone needed an exception to that rule?"
        } else if has("deadline", "go live", "go-live", "rollout", "tomorrow", "by friday", "before launch", "next week") {
            kind = "Commitment"
            question = "What still needs to be confirmed before we can promise that date?"
        } else if has("access", "permission", "can see", "able to see", "shared across", "allowed to") {
            kind = "Visibility"
            question = "If someone belongs to two teams, which records should they be able to see?"
        } else if has("can we add", "could we also", "would be nice", "would it be possible", "can you add") {
            kind = "Scope"
            question = "What would this change let you do that you can’t do today, and is it needed for launch?"
        } else if disputed || force || (mode == .discovery && has("usually", "normally", "we need", "we want", "depends", "we have to", "the process", "we use")) {
            kind = mode == .demo ? "Check behavior" : "Discovery"
            question = mode == .demo ? "Can you pick one example and show what you expected to happen instead?" : "Can we walk through a recent case where the usual process broke down?"
        } else { return nil }
        let hits = rank(input, prior: prior)
        return Cue(kind: kind, question: question, hits: hits, trigger: input)
    }
}
