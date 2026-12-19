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

    private func rank(_ text: String, prior: [String]) -> [Passage] {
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
            question = "Did that estimate include saving through the real API, checking permissions and testing existing records, or just the prototype UI?"
        } else if moving && has("cloudflare","railway","vercel","hosting","frontend","backend","infrastructure","deployments") {
            kind = "Hosting migration"
            question = "Which services can move independently, and what happens to stored data and background jobs if we roll back?"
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
