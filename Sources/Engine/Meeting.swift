import Foundation
public struct Meeting {
    public var coach = Coach()
    public var recall = Recall()
    public var mode = Mode.demo
    public private(set) var turns: [Turn] = []
    public var names: [Int:String] = [:]
    public var history: [String] { turns.map(\.text) }
    public var cueTurn: Turn? { cue == nil ? nil : turns.dropLast(sourceTurn - cuePosition).last }
    public mutating func assign(_ id: UUID, voice: Int?) {
        if let i = turns.firstIndex(where: { $0.id == id }) { turns[i].voice = voice }
    }
    public private(set) var cue: Cue?
    public private(set) var pending: [String] = []
    public private(set) var replayPosition = 0
    public var context: [String] {
        let offset = cue == nil ? 0 : sourceTurn - cuePosition
        return turns.dropLast(offset + 1).suffix(2).map { $0.label(names) + ": " + $0.text }
    }
    public private(set) var saved: [String] = []
    public init() {}
    private var cuePosition = 0
    private var discarded: String?
    private var sourceTurn = 0

    public mutating func queue(_ text: String) {
        replayPosition = 0
        let body = text.components(separatedBy: "\nTranscript:").last ?? text
        pending = body.replacingOccurrences(of: "\u{2028}", with: " ")
            .replacingOccurrences(of: "**", with: "")
            .components(separatedBy: .newlines)
            .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            .filter { !$0.isEmpty && $0 != "Transcript:" }
    }

    public mutating func advance() {
        guard !pending.isEmpty else { return }
        replayPosition += 1
        hear(pending.removeFirst(),speaker:.replay)
    }

    public mutating func stopReplay() {
        pending.removeAll()
        replayPosition = 0
    }

    public mutating func hear(_ text: String, force: Bool = false, speaker: Speaker = .others, voice: Int? = nil) {
        let turn = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(4000))
        guard !turn.isEmpty else { return }
        turns.append(Turn(turn,speaker:speaker,voice:voice))
        sourceTurn += 1
        if turns.count > 300 { turns.removeFirst() }
        let resolved = ["i did confirm", "we confirmed", "already confirmed", "that answers", "we resolved", "never mind", "issue is resolved"]
        if !force && resolved.contains(where: { turn.lowercased().contains($0) }) {
            cue = nil
            return
        }
        if !force && turn == discarded { return }
        discarded = nil
        if let next = suggest(turn, speaker:speaker, prior:Array(history.dropLast().suffix(2)), force:force) {
            if !force && next.trigger == cue?.trigger { return }
            cue = next
            cuePosition = sourceTurn
        } else if sourceTurn - cuePosition >= 3 { cue = nil }
    }

    private func suggest(_ turn: String, speaker: Speaker, prior: [String], force: Bool) -> Cue? {
        if speaker != .replay, let memory = recall.suggest(turn) { return memory }
        if !force && speaker == .you {
            let phrase = turn.lowercased().replacingOccurrences(of:"’",with:"'")
            guard ["i'll ", "we'll ", "i will ", "we will ", "i promise", "we can deliver", "i can deliver"].contains(where:phrase.contains) else { return nil }
            return Cue(kind:"Commitment",question:"Before I commit to that, what dependencies should we check?",
                       hits:[],trigger:turn)
        }
        return coach.suggest(turn,prior:prior,mode:mode,force:force)
    }

    public mutating func reconsider() {
        guard let question = cue?.trigger ?? history.last else { return }
        if cue == nil { cuePosition = sourceTurn }
        cue = suggest(question,speaker:cueTurn?.speaker ?? .typed,prior:context,force:true)
    }

    public mutating func dismiss() {
        discarded = cue?.trigger
        cue = nil
    }

    public mutating func save(_ question: String) {
        if !saved.contains(question) { saved.append(question) }
    }

    public mutating func unsave(_ question: String) { saved.removeAll { $0 == question } }

    public static func example() -> Meeting {
        var meeting = Meeting()
        meeting.coach.add("The campsite booking system uses Arrival Phone for reminders. Billing Phone is only for invoices.", source:"Booking guide")
        meeting.coach.add("An incomplete reminder means the visitor email or phone is missing. Check both fields.",source:"Reminder rules")
        meeting.coach.add("Of 12 flagged bookings, 9 already have an arrival phone on file.",source:"Practice report")
        meeting.queue("""
        Guide: Several bookings have an incomplete reminder. We should ask visitors for phone numbers.
        Host: Are we pulling the right phone number for each booking?
        Guide: We have an Arrival Phone and a Billing Phone field. Which phone is mapped?
        Host: We confirmed the reminder mapping uses Arrival Phone.
        Guide: Why is the total for flagged bookings higher than expected?
        """)
        meeting.advance()
        meeting.advance()
        return meeting
    }
}
