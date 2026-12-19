import Foundation

public struct Review {
    public let title: String
    public let heard: [Turn]
    public let decisions: [Turn]
    public let followUps: [Turn]
    public let otherSuggestions: [String]

    public init(_ record: Conversation) {
        title = record.displayName
        let spoken = record.turns.filter { [.you,.others,.room].contains($0.speaker) }
        heard = spoken.filter { $0.text.contains("?") }
        let statements = record.turns.filter { !$0.text.contains("?") && $0.speaker != .replay }
        func mentions(_ turn: Turn, _ phrases: [String]) -> Bool {
            let text = turn.text.lowercased().replacingOccurrences(of:"’",with:"'")
            return phrases.contains(where:text.contains)
        }
        followUps = statements.filter {
            mentions($0,["still need","pending","unresolved","not resolved","not decided","open question","follow up","blocked","need to confirm"])
        }
        let pending = Set(followUps.map(\.id))
        decisions = statements.filter {
            !pending.contains($0.id) && mentions($0,["we agreed","we decided","we chose","we confirmed","we will ","i will ","i'll ","we'll ","we promised","signed off"])
        }
        let shown = Set((record.challenges ?? []).map(\.question))
        otherSuggestions = record.questions.filter { !shown.contains($0) }
    }
}

public extension Conversation {
    var displayName: String {
        guard title == "Untitled meeting" || title == "Meeting" || title == projectLabel else { return title }
        let first = turns.first(where:{ $0.text.count > 14 }) ?? turns.first
        guard let first else { return title }
        return String(first.text.prefix(68)) + (first.text.count > 68 ? "…" : "")
    }

    func contains(_ term: String, in records: [Conversation]) -> Bool {
        if matches(term) { return true }
        return challenges?.contains { event in
            event.citations.contains { reference in
                guard let hit = reference.resolve(in:records,scope:project) else { return false }
                return hit.text.localizedCaseInsensitiveContains(term) || hit.source.localizedCaseInsensitiveContains(term)
            }
        } == true
    }
}
