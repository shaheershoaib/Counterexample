import Foundation

public struct Recall {
    private struct Fact {
        let topic: Set<String>
        let open: Bool
        let passage: Passage
    }
    private var facts: [Fact] = []
    public var sources: [String] { Array(Set(facts.map(\.passage.source))).sorted() }
    private static let days = Set("monday tuesday wednesday thursday friday saturday sunday".split(separator:" ").map(String.init))
    private static let filler = Coach.tokens("decided agreed confirmed promise promised must still need pending blocked unresolved open question issue resolved fixed due going deliver deadline next last also review change changed said think now would previous ready")
    private static func topic(_ text: String) -> Set<String> {
        Coach.tokens(text).subtracting(filler).subtracting(days).filter { Int($0) == nil }
    }
    private static func overlaps(_ a: Set<String>, _ b: Set<String>) -> Bool {
        let count = a.intersection(b).count
        return count >= 2 && count * 2 >= min(a.count,b.count)
    }

    public init(_ records: [Conversation] = [], scope: String? = nil, before: Date = Date()) {
        guard let scope, !scope.isEmpty else { return }
        let past = records.filter { $0.project == scope && $0.updated < before }.sorted { $0.updated < $1.updated }
        for record in past.suffix(30) {
            let day = record.started.formatted(date:.abbreviated,time:.omitted)
            for (index,turn) in record.turns.enumerated() where turn.speaker != .replay {
                let text = turn.text.lowercased()
                let open = ["unresolved","not resolved","not decided","still need","pending","blocked","open question"].contains(where:text.contains)
                let closed = !open && ["resolved","fixed","signed off","settled"].contains(where:text.contains)
                let decided = !text.hasSuffix("?") && ["we agreed","we decided","confirmed","i'll ","i’ll ","i will ","we will ","we'll ","we’ll ","must ","we chose","we promised"].contains(where:text.contains)
                guard open || closed || decided else { continue }
                let topic = Self.topic(text)
                guard topic.count >= 2 else { continue }
                facts.removeAll { Self.overlaps(topic,$0.topic) && (!open || $0.open) }
                guard open || decided else { continue }
                let source = "\(day) · \(record.title) · \(turn.label(record.names))"
                facts.append(Fact(topic:topic,open:open,passage:Passage(source:source,line:index+1,text:turn.text,meetingID:record.id,turnID:turn.id)))
                if facts.count > 400 { facts.removeFirst() }
            }
        }
    }

    public func suggest(_ input: String) -> Cue? {
        guard !facts.isEmpty else { return nil }
        let topic = Self.topic(input)
        guard let fact = facts.filter({ Self.overlaps($0.topic,topic) }).max(by:{
            $0.topic.intersection(topic).count < $1.topic.intersection(topic).count
        }) else { return nil }
        let old = Coach.tokens(fact.passage.text), new = Coach.tokens(input)
        let a = old.intersection(Self.days), b = new.intersection(Self.days)
        let x = old.filter { Int($0) != nil }, y = new.filter { Int($0) != nil }
        let kind: String, question: String
        if fact.open {
            kind = "Open issue"
            question = "Did we resolve the issue from our last discussion, or does it still affect this?"
        } else if a.count == 1, b.count == 1, a != b, let first = a.first, let second = b.first {
            kind = "Possible change"
            question = "I heard \(second.capitalized) just now. Has the plan changed from \(first.capitalized)?"
        } else if x.count == 1, y.count == 1, x != y {
            kind = "Possible change"
            question = "Are we revising the earlier figure, or are these numbers measuring different things?"
        } else {
            kind = "Earlier decision"
            question = "Does our earlier decision still apply here, or has something changed?"
        }
        return Cue(kind:kind,question:question,hits:[fact.passage],trigger:input)
    }
}
