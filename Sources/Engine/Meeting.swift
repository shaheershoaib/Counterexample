import Foundation
public struct Meeting {
    public var coach = Coach()
    public var recall = Recall()

    public mutating func prepareLiveEvidence(for text: String, projects: [String]) -> Set<String> {
        let subject = Coach.liveSubject(text,projects:projects)
        let remembered = recall.suggest(text)?.hits.filter { Coach.supports($0,subject:subject) } ?? []
        let hits = remembered.isEmpty ? coach.rank(text,prior:context,subject:subject) : remembered
        cue?.hits = hits
        return subject
    }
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
        return turns.dropLast(offset + 1).suffix(priorCount(offset)).map { $0.label(names) + ": " + $0.text }
    }
    public private(set) var saved: [String] = []
    public init() {}
    private var cuePosition = 0
    private var discarded: String?
    private var sourceTurn = 0
    private var contextFloor = 0
    private func priorCount(_ offset: Int = 0) -> Int {
        min(2,max(0,sourceTurn - offset - 1 - contextFloor))
    }

    // Keep the claim and the question together even when the answer takes several turns.
    public struct Exchange: Identifiable {
        public let id = UUID()
        public let claim: String
        public let kind: String
        public let question: String
        public let previous: [String]
        public let reply: String?
        public var explanation = ""
        public var resolved = false
        public var context: [String] {
            let label = "Challenge raised, not evidence. " + (question.hasSuffix("?") ? "Question: " : "Statement: ")
            return previous + (question.isEmpty ? [] : [label + question]) + (reply.map { ["Reply: " + $0] } ?? [])
        }
    }
    public private(set) var exchange: Exchange?
    private var exchangeTurn = 0
    private var outsideScope = false
    public var externalWork: Bool {
        if outsideScope { return true }
        let claim = exchange?.claim ?? cue?.trigger ?? ""
        let recent = (exchange?.context ?? []) + turns.dropLast().suffix(min(5,max(0,sourceTurn - 1 - contextFloor))).map(\.text)
        return WorkEvidence.external(([claim] + recent + [turns.last?.text ?? ""]).joined(separator:"\n"))
    }

    public mutating func asked(_ wording: String, about earlier: String? = nil) {
        guard let claim = earlier ?? exchange?.claim ?? cue?.trigger else { return }
        outsideScope = externalWork
        exchange = Exchange(claim:claim,kind:exchange?.kind ?? cue?.kind ?? "Claim",
                            question:wording,previous:Array((exchange?.context ?? context).suffix(5)),reply:nil)
        exchangeTurn = sourceTurn
        self.cue = nil
    }

    // Routing only. The model decides whether the new turn warrants a response.
    private static func elaboration(_ text: String) -> Bool {
        text.contains(#/(?i)(?:^|\b(?:asks?|asked|says?|said)\s*[:,]?\s*["'“]?)(?:why(?: not| is that| would that be| does (?:it|that) matter)?|how (?:so|come|would that work)|what (?:do you mean|makes you say that|about that)|(?:can|could) you (?:explain|elaborate|give an example)|for example|tell me more|such as)[?.!'"”\s]*$/#)
    }

    public private(set) var explanationTarget: UUID?
    public var directExplanation: Bool {
        guard let reply = exchange?.reply, wantsExplanation else { return false }
        return reply.wholeMatch(of:#/(?i)(?:[\p{L}'’-]+ (?:asks?|asked|says?|said)\s*[:,]?\s*["'“]?)?(?:why|how so|how come|why is that|why does that matter|can you give an example|for example|what do you mean)[?!. "'”]*/#) != nil
    }

    public var wantsExplanation: Bool { exchange?.reply.map(Self.elaboration) == true }

    // Local quotation only. Do not promote a participant's assertion to independent evidence.
    public var earlierStatement: String? {
        guard let latest = turns.last, !wantsExplanation else { return nil }
        let terms = Coach.liveSubject(latest.text,projects:[]).filter { $0.count >= 4 }
        guard terms.count >= 2 else { return nil }
        let prior = turns.dropLast().suffix(min(5,max(0,sourceTurn - 1 - contextFloor)))
        var best = 1, match: String?
        for turn in prior.reversed() where turn.text != latest.text {
            let text = String(turn.text.prefix(220))
            let score = terms.intersection(Coach.tokens(text)).count
            guard score > best, ModelReview.shareable(text) else { continue }
            best = score
            match = turn.label(names) + " · " + text
        }
        return match
    }

    // Speech arrives in fragments. Join one speaker's unfinished sentence, never across a topic boundary.
    private func statement(before offset: Int = 0, anyTopic: Bool = false) -> ArraySlice<Turn> {
        let end = turns.count - offset
        guard end > 0 else { return [] }
        let last = turns[end - 1], floor = anyTopic ? 0 : max(0,turns.count - (sourceTurn - contextFloor))
        var start = end - 1, size = last.text.count
        while last.speaker != .typed, last.speaker != .replay, start > floor {
            let prior = turns[start - 1]
            size += prior.text.count + 1
            guard prior.speaker == last.speaker, prior.voice == last.voice, size <= 400,
                  !prior.text.contains(#/[.?!…]["'”’)]?$/#) else { break }
            start -= 1
        }
        return turns[start..<end]
    }

    public func statement(endingAt id: UUID) -> String {
        guard let i = turns.firstIndex(where:{ $0.id == id }) else { return "" }
        return statement(before:turns.count - 1 - i,anyTopic:true).map(\.text).joined(separator:" ")
    }

    // Five entries reach the model. Fragments from one voice share an entry instead of using them up.
    public var liveContext: [String] {
        let offset = cue == nil ? 0 : sourceTurn - cuePosition
        let used = offset + statement(before:offset).count
        var entries: [(label:String,text:String)] = []
        for turn in turns.dropLast(used).suffix(max(0,sourceTurn - contextFloor - used)).reversed() {
            let label = turn.label(names)
            if let next = entries.last, next.label == label, turn.speaker != .typed, turn.speaker != .replay,
               turn.text.count + next.text.count < 200 {
                entries[entries.count - 1].text = turn.text + " " + next.text
            } else if entries.count < 5 { entries.append((label,turn.text)) } else { break }
        }
        return entries.reversed().map { $0.label + ": " + $0.text }
    }

    private static func changesTopic(_ text: String) -> Bool {
        ["new topic","moving on","separately","unrelated","switching gears"].contains(where:text.lowercased().hasPrefix)
    }

    // A correction or a new topic replaces the point under review. Other speech can wait for it.
    public static func redirects(_ text: String) -> Bool {
        let lower = text.lowercased()
        return changesTopic(text) || lower.prefixMatch(of:#/(?:no|nope|not|wait|sorry|wrong)\b/#) != nil ||
            lower.contains(#/\b(?:actually|instead|correction|scratch that|i meant|that(?:['’]s| is| was) (?:not|wrong))\b/#) ||
            // A long sentence often contains a "not" without taking anything back.
            (lower.split(whereSeparator:\.isWhitespace).count <= 6 && lower.contains(#/\b(?:not|never|changed|\w+n['’]t)\b/#))
    }

    private mutating func continueExchange(_ text: String, speaker: Speaker, wording: String?, advising: Bool) -> Bool {
        if speaker == .replay { return false }
        if let cue, [advising ? nil : cue.question,wording].compactMap({ $0 }).contains(where:{ line in
            guard advising, !line.hasSuffix("?") else { return Coach.repeats(text,question:line) }
            // A correction can use all the same keywords in a different order or add "not".
            func words(_ value: String) -> [Substring] {
                value.lowercased().split { $0.isWhitespace || $0.isPunctuation }
            }
            return speaker != .others && !line.isEmpty && words(text) == words(line)
        }) {
            asked(text)
            return true
        }
        let lower = text.lowercased()
        let topic = exchange?.kind ?? cue?.kind
        guard let topic, exchange?.resolved != true else { return false }
        // The rest of an unfinished reply still belongs to that reply.
        if advising, let open = exchange, open.reply != nil, exchangeTurn == sourceTurn - 1, statement().count > 1 {
            let reply = statement().map(\.text).joined(separator:" ")
            exchange = Exchange(claim:open.claim,kind:open.kind,question:open.question,previous:open.previous,reply:reply)
            exchangeTurn = sourceTurn
            cuePosition = sourceTurn
            cue = Cue(kind:"Follow-up",question:"",hits:[],trigger:reply)
            return true
        }
        let waiting = exchange?.reply == nil && exchange != nil
        if waiting && sourceTurn - exchangeTurn > 10 { return false }
        if lower.wholeMatch(of:#/(?:ok(?:ay)?|thanks?|one (?:moment|second)|let me check|hang on|um+|uh+)[.!, ]*/#) != nil {
            return waiting || cue != nil
        }
        let explanation = advising && Self.elaboration(text)
        guard (speaker != .you || explanation), (!lower.hasSuffix("?") || explanation),
              !Self.changesTopic(text) else { return false }
        let fresh = advising ? nil : coach.suggest(text,mode:mode)
        let prototype = !advising && topic == "Prototype estimate"
        let aboutEstimate = prototype && ["prototype","backend","endpoint","real api","production","mock","permission","ci ","pipeline","ui only","frontend","existing records"].contains(where:lower.contains)
        let response = ["he said","she said","they said","yes","no,","actually","we did","i did","it was","we tested","we confirmed","that's right","the answer"].contains(where:lower.hasPrefix) || lower.contains(" said ")
        if let fresh {
            let detail = aboutEstimate && ["Visibility","Check behavior","Exception"].contains(fresh.kind)
            if !detail && !(fresh.kind == topic && (response || waiting)) { return false }
        }
        let clarification = advising && lower.contains(#/^(?:to clarify|except|but |because |that assumes|we already|that's|that was|it was|the reason|in fact|not quite|correction|only |we also )/#)
        guard waiting || response || aboutEstimate || explanation || clarification else { return false }
        guard let claim = exchange?.claim ?? cue?.trigger else { return false }
        let question = waiting ? exchange?.question ?? "" : ""
        var prior = exchange.map { $0.reply == nil ? $0.previous : $0.context } ?? context
        // Keep the first clarification and latest exchange within the five entries shared with Live.
        if advising, prior.count > 3, let first = prior.dropLast(3).first(where:{ $0.hasPrefix("Reply: ") }) {
            prior = [first] + prior.suffix(2)
        }
        explanationTarget = explanation ? cueTurn?.id : nil
        let next = Exchange(claim:claim,kind:topic,question:question,previous:Array(prior.suffix(5)),reply:text)
        exchange = next
        exchangeTurn = sourceTurn
        if advising {
            cuePosition = sourceTurn
            cue = Cue(kind:"Follow-up",question:"",hits:[],trigger:text)
            return true
        }
        let fallback = Coach.reply(to:next)
        apply(fallback,to:next.id)
        return true
    }

    public mutating func apply(_ reply: Coach.Reply, to id: UUID) {
        guard let exchange, exchange.id == id, let text = exchange.reply else { return }
        self.exchange?.explanation = reply.reason
        self.exchange?.resolved = reply.resolved
        cuePosition = exchangeTurn
        guard !reply.resolved, let question = reply.question, !Coach.repeats(question,question:exchange.question) else {
            cue = nil
            return
        }
        let hits = coach.rank(text,prior:[exchange.claim,exchange.question],prototype:exchange.kind == "Prototype estimate")
        cue = Cue(kind:"Follow-up",question:question,hits:hits,trigger:text)
    }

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

    public mutating func hear(_ text: String, force: Bool = false, speaker: Speaker = .others, voice: Int? = nil, wording: String? = nil, advising: Bool = false) {
        let turn = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(4000))
        guard !turn.isEmpty else { return }
        if cue != nil || exchange != nil { outsideScope = externalWork }
        turns.append(Turn(turn,speaker:speaker,voice:voice))
        sourceTurn += 1
        if turns.count > 300 { turns.removeFirst() }
        if continueExchange(turn,speaker:speaker,wording:wording,advising:advising) { return }
        outsideScope = false
        if exchange != nil || (advising && Self.changesTopic(turn)) {
            contextFloor = sourceTurn - 1
            exchange = nil
            cue = nil
        }
        if advising {
            let turn = statement().map(\.text).joined(separator:" ")
            guard turn != discarded else { return }
            let prior = Array(history.dropLast().suffix(priorCount()))
            guard speaker == .typed || turn.hasSuffix("?") || turn.split(whereSeparator:\.isWhitespace).count >= 4 ||
                  Self.elaboration(turn) || suggest(turn,speaker:speaker,prior:prior,force:false) != nil else { return }
            cue = Cue(kind:"Claim",question:"",hits:[],trigger:turn)
            cuePosition = sourceTurn
            discarded = nil
            return
        }
        let resolved = ["i did confirm", "we confirmed", "already confirmed", "that answers", "we resolved", "never mind", "issue is resolved"]
        if !force && resolved.contains(where: { turn.lowercased().contains($0) }) {
            cue = nil
            return
        }
        if !force && turn == discarded { return }
        discarded = nil
        if let next = suggest(turn, speaker:speaker, prior:Array(history.dropLast().suffix(priorCount())), force:force) {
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

    public mutating func prepareLatest() {
        guard let turn = turns.last, cueTurn?.id != turn.id else { return }
        exchange = nil
        cuePosition = sourceTurn
        let prior = Array(history.dropLast().suffix(priorCount()))
        cue = Cue(kind:"Claim",question:"",hits:coach.rank(turn.text,prior:prior),trigger:turn.text)
    }

    public mutating func reconsider() {
        if let exchange {
            if let cue, let text = exchange.reply {
                let hits = coach.rank(text,prior:[exchange.claim,exchange.question],prototype:exchange.kind == "Prototype estimate")
                self.cue = Cue(kind:cue.kind,question:cue.question,hits:hits,trigger:text)
            }
            return
        }
        guard let question = cue?.trigger ?? history.last else { return }
        if cue == nil { cuePosition = sourceTurn }
        cue = suggest(question,speaker:cueTurn?.speaker ?? .typed,prior:context,force:true)
    }

    public mutating func dismiss() {
        contextFloor = sourceTurn
        outsideScope = false
        exchange = nil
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
