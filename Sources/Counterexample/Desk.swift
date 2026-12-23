import ServiceManagement
import SwiftUI
import Engine
import UniformTypeIdentifiers
import OSLog

struct MeetingCountdown: Equatable {
    let event: Appointment
    let minutes: Int

    var remaining: String {
        minutes < 60 ? "\(minutes)m" : "\(minutes / 60)h \(minutes % 60)m"
    }
}

struct MeetingCue: Equatable {
    enum Phase: String { case soon = "Starting soon", current = "Now", recent = "Recently ended" }
    let event: Appointment
    let phase: Phase
    var priority: Int {
        if phase == .recent { return 3 }
        if event.joinURL == nil { return 2 }
        return phase == .soon ? 0 : 1
    }
}

// Match the calendar's deduplication key without retaining notes or links.
struct Occurrence: Hashable {
    let title: String
    let start: Date
    let calendarUID: String?
    init(_ event: Appointment) { title = event.title; start = event.start; calendarUID = event.calendarUID }
}

@MainActor
final class Desk: ObservableObject {
    let check = Investigation()
    @Published var opensAtLogin = false
    var loginStatus: @Sendable () -> Bool = { SMAppService.mainApp.status == .enabled }
    let models: ReviewSettings
    private let defaults: UserDefaults?
    @Published var workRoot: URL? {
        didSet {
            defaults?.set(workRoot?.path,forKey:"workRepositoryFolder")
            models.liveEnabled = false
            check.resetResult()
        }
    }
    var inspectWork: ((URL,String,String?,[String]) async -> [(String,String)])?

    enum FolderAccess { case idle, checking, allowed, unavailable }
    @Published private(set) var folderAccess = FolderAccess.idle
    private var folderTask: Task<Void,Never>?
    private var preparation: Task<Void,Never>?
    private(set) var workIndex: WorkEvidence.Index?

    private func prepareHistory() {
        preparation?.cancel()
        workIndex = nil
        guard advising, folderAccess == .allowed, let root = workRoot, inspectWork == nil,
              !externalWork, !holdContext || project != nil else { return }
        let catalog = repositories, selected = project
        preparation = Task { [weak self] in
            while !Task.isCancelled {
                let index = await WorkEvidence.prepare(root:root,project:selected,repositories:catalog)
                guard !Task.isCancelled, self?.advising == true, self?.workRoot == root,
                      self?.repositories == catalog, self?.project == selected else { return }
                self?.workIndex = index
                try? await Task.sleep(for:.seconds(90))
            }
        }
    }
    private var folderWaiter: AsyncStream<Void>.Continuation?
    var probeFolder: ((URL) async -> Bool)?

    private func prepareFolder() {
        guard advising, !holdContext || project != nil, folderAccess == .idle, let root = workRoot,
              inspectWork == nil || probeFolder != nil else { return }
        folderAccess = .checking
        folderTask = Task { [weak self,probeFolder] in
            guard !Task.isCancelled else { return }
            let allowed: Bool
            if let probeFolder { allowed = await probeFolder(root) }
            else { allowed = await Task.detached { WorkEvidence.canList(root) }.value }
            guard !Task.isCancelled, self?.workRoot == root else { return }
            self?.folderAccess = allowed ? .allowed : .unavailable
            if allowed { self?.prepareHistory() }
            self?.folderWaiter?.finish()
            self?.folderWaiter = nil
        }
    }

    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
        models = ReviewSettings(defaults:defaults)
        workRoot = defaults?.string(forKey:"workRepositoryFolder").map { URL(fileURLWithPath:$0,isDirectory:true) }
        models.onEnable = { [weak self] in
            guard let self else { return }
            if self.defaults === UserDefaults.standard, self.advising, let plan = self.models.codexPreparation {
                self.models.live.prepareCodex(parallel:plan.parallel,model:plan.model)
            }
            self.prepareFolder()
        }
        // Leave the finishing review's own update before starting the next one.
        models.live.onIdle = { [weak self] in Task { @MainActor in self?.reviewNext() } }
        models.live.onWithdraw = { [weak self] in
            self?.preparation?.cancel()
            self?.preparation = nil
            self?.workIndex = nil
            self?.folderTask?.cancel()
            self?.folderTask = nil
            self?.folderWaiter?.finish()
            self?.folderWaiter = nil
            self?.folderAccess = .idle
            if self?.meeting.exchange != nil { self?.meeting.dismiss() }
        }
    }

    func workLookup(_ claim: String, project: String?, live: Bool = false) -> (() async -> WorkEvidence.Snapshot)? {
        guard !WorkEvidence.external(claim), let root = workRoot else { return nil }
        func lookup(_ scope: String?, _ repos: [String]) -> () async -> WorkEvidence.Snapshot {
            { [weak self,inspectWork] in
                if live {
                    guard let self, self.advising, self.workRoot == root, !Task.isCancelled else { return WorkEvidence.Snapshot([]) }
                    self.prepareFolder()
                    if self.folderAccess == .checking {
                        // Race permission against the coalescing window. A prompt can block indefinitely.
                        let (stream,waiter) = AsyncStream<Void>.makeStream()
                        self.folderWaiter?.finish()
                        self.folderWaiter = waiter
                        let timeout = Task {
                            try await Task.sleep(for:.milliseconds(50),tolerance:.milliseconds(2))
                            waiter.finish()
                        }
                        var iterator = stream.makeAsyncIterator()
                        _ = await iterator.next()
                        timeout.cancel()
                        guard self.folderAccess != .idle, self.advising, self.workRoot == root else { return WorkEvidence.Snapshot([]) }
                    }
                    guard !Task.isCancelled else { return WorkEvidence.Snapshot([]) }
                    if self.folderAccess == .checking {
                        return WorkEvidence.Snapshot([],limitation:"Still waiting for folder access. Retry when access is ready.",canRetry:true)
                    }
                    if self.folderAccess == .unavailable {
                        return WorkEvidence.Snapshot([],limitation:"Git folder unavailable. Reconnect it, then choose Review latest.",canRetry:true)
                    }
                }
                if let inspectWork { return WorkEvidence.Snapshot(await inspectWork(root,claim,scope,repos)) }
                return await WorkEvidence.snapshot(root:root,claim:claim,project:scope,repositories:repos,live:live,index:live ? self?.workIndex : nil)
            }
        }
        if project == nil || !projects.contains(where:{ $0.lowercased() == project?.lowercased() }) {
            let keys = MeetingContext.identifiers(in:claim,projects:projects)
            if keys.count > 1 {
                guard live, project == nil else { return nil }
                let matches = repositories.filter { path in
                    guard let name = path.split(separator:"/").last,
                          let key = MeetingContext.key(for:String(name)) else { return false }
                    return keys.contains(key)
                }
                return matches.isEmpty ? nil : lookup(nil,matches)
            }
            // A client name can narrow trusted Git clones without linking any meeting history.
            if let family = project ?? keys.first {
                guard keys.isEmpty || keys.contains(family.lowercased()) else { return nil }
                let repos = repositories.filter { path in
                    guard let leaf = path.split(separator:"/").last else { return false }
                    return MeetingContext.key(for:String(leaf)) == family.lowercased()
                }
                guard !repos.isEmpty else { return nil }
                return lookup(nil,repos)
            }
        }
        return lookup(project,repositories)
    }

    func chooseWorkRoot(using pick: @MainActor (URL?) -> URL? = { current in
        let picker = NSOpenPanel()
        picker.directoryURL = current
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        picker.message = "Choose a parent folder of Git repositories. Reviews can share matching names, revisions, file paths, markup changes and architecture facts. No raw patches."
        picker.prompt = "Use this folder"
        return picker.runModal() == .OK ? picker.url : nil
    }) {
        if let selection = pick(workRoot) { workRoot = selection }
    }
    @Published var showingSettings = false

    func investigateCue() {
        var text: String
        if let exchange = meeting.exchange {
            text = ([exchange.claim] + exchange.context).joined(separator:"\n")
        } else if let cue = meeting.cue {
            text = cue.trigger
        } else { return }
        if externalWork && !WorkEvidence.external(text) { text = "Scope: on their end.\n" + text }
        receive(Selection(text:text,notice:nil))
    }

    var livePreview: String {
        if models.previewsCheck && meeting.cueTurn?.id != meeting.turns.last?.id { return "" }
        return meetingPreview(automatic:false)
    }

    private var workClaim: String {
        guard let exchange = meeting.exchange else { return meeting.cue?.trigger ?? "" }
        return ([exchange.claim] + exchange.context.filter { $0.hasPrefix("Reply: ") }).joined(separator:"\n")
    }

    var externalWork: Bool { meeting.externalWork }

    private var reviewHits: [Passage] {
        externalWork ? [] : meeting.cue?.hits ?? []
    }

    private var previousSuggestion: String? {
        guard meeting.wantsExplanation, !externalWork, let id = meeting.explanationTarget,
              let advice = models.live.advice(for:id), !advice.raised else { return nil }
        return advice.line
    }

    private func meetingPreview(automatic: Bool) -> String {
        if automatic, let cue = meeting.cue {
            let exchange = meeting.exchange
            let turns = exchange?.context ?? meeting.liveContext
            let hits = reviewHits.map { $0.source + " · " + $0.text }
            var preview = ModelReview.preview(claim:exchange?.claim ?? cue.trigger,evidence:hits,
                                              conversation:turns,live:true,external:externalWork,structured:models.provider == .apple)
            if meeting.wantsExplanation {
                preview += "\nThe latest turn asks for an explanation. Give the missing causal step and a different concrete consequence."
                if let line = previousSuggestion {
                    preview += "\nPrior private suggestion (not confirmed spoken, not evidence): " + line
                }
            }
            if !holdContext, !externalWork, project == nil {
                let keys = MeetingContext.identifiers(in:workClaim,projects:projects).sorted()
                if !keys.isEmpty {
                    preview += "\nPossible project names in the conversation: " + keys.prefix(12).joined(separator:", ")
                    preview += ". Interpret acronyms in context. Comparison targets do not identify where the work happened."
                }
            }
            return preview
        }
        if let exchange = meeting.exchange {
            let hits = reviewHits.map { $0.source + " · " + $0.text }
            return ModelReview.preview(claim:exchange.claim,evidence:hits,cueKind:exchange.kind,conversation:exchange.context,live:automatic,external:externalWork)
        }
        guard let cue = meeting.cue else { return "" }
        let context = meeting.context.map { "Earlier in this meeting: " + $0 }
        let sources = reviewHits.map { $0.source + " · " + $0.text }
        return ModelReview.preview(claim:cue.trigger,evidence:sources,cueKind:cue.kind,conversation:context,live:automatic,external:externalWork)
    }
    private var advising: Bool {
        models.liveEnabled && models.canAdvise && !example && !replaying && !ended
    }

    private func currentAdvice(subject: Set<String>) -> ReviewMaterial {
        let turn = meeting.cueTurn?.id, scope = current.project, token = session
        let context = workClaim, outside = externalWork
        let off = outside || (holdContext && project == nil) || scope != MeetingContext.scope(project,projects:projects,repositories:repositories)
        let heard = meeting.turns.last?.text
        let version = revision, selected = project, held = holdContext, catalog = repositories
        let grant = models.authorization, ready = !indexing && !fetching
        return ReviewMaterial(documents:outside ? [] : activeSources,evidenceCount:reviewHits.count,
                              subject:subject,earlier:meeting.earlierStatement,currentSources:{ [weak self] in
            guard let self else { return false }
            return self.revision == version && self.repositories == catalog &&
                self.models.authorization == grant && self.externalWork == outside
        },reuseAllowed:{ [weak self] in
            guard let self, ready, !self.indexing, !self.fetching else { return false }
            return self.advising && self.session == token && self.revision == version &&
                self.current.project == scope && self.project == selected && self.holdContext == held &&
                self.repositories == catalog && self.models.authorization == grant && self.externalWork == outside
        },heardQuestion:heard?.hasSuffix("?") == true ? heard : nil,
                              previousSuggestion:previousSuggestion ?? (meeting.wantsExplanation ? meeting.exchange?.question : nil),
                              suggested:meeting.exchange == nil && meeting.cueTurn?.speaker != .typed ? suggestions.compactMap(\.advice.line) : [],
                              work:off ? nil : workLookup(context,project:project,live:true),turnID:turn,
                              passages:livePassages,valid:{ [weak self] in
            guard let self else { return false }
            return self.advising && self.session == token && self.current.project == scope &&
                self.liveTurn == turn &&
                self.project == selected && self.holdContext == held && self.externalWork == outside
        })
    }

    var livePassages: [String] {
        zip(ModelReview.labels,reviewHits).map { code,hit in
            "[\(code)] " + (hit.source + " · " + hit.text).prefix(200)
        }
    }

    var liveMaterial: ReviewMaterial {
        let id = meeting.cue?.id, thread = meeting.exchange?.id, version = revision, scope = current.project
        let latest = meeting.turns.last?.id
        let files = example || replaying || externalWork ? [] : activeSources
        return ReviewMaterial(documents:files,valid:{ [weak self] in
            guard let self else { return false }
            return self.meeting.turns.last?.id == latest && self.revision == version && self.meeting.exchange?.id == thread &&
                self.meeting.cue?.id == id && self.current.project == scope
        })
    }

    @Published var current = Conversation()
    @Published var records: [Conversation] = []
    @Published var retaining = true
    @Published var memoryID: UUID?
    enum Surface: String, CaseIterable {
        case live = "Live", check = "Check", memory = "Memory"
        var icon: String {
            switch self {
            case .live: return "waveform"
            case .check: return "text.magnifyingglass"
            case .memory: return "books.vertical"
            }
        }
    }
    @Published var surface = Surface.live
    @Published var manual = false {
        didSet { if manual && !oldValue { prepareMeetingAI() } }
    }
    private func prepareMeetingAI() {
        guard !ended, !example, !replaying else { return }
        models.startMeeting()
    }
    var idle: Bool { canReplay && !manual && manualSources.isEmpty && !holdContext }
    var canReplay: Bool {
        draft.isEmpty && !ended && client == nil && appointment == nil && choices.isEmpty &&
            !example && !replaying && audio.status == nil && meeting.turns.isEmpty && project == nil &&
            current.project == nil
    }

    func receive(_ selection: Selection) {
        surface = .check
        check.clear()
        if let text = selection.text { check.analyze(text,desk:self) }
        else { check.notice = selection.notice ?? "" }
    }

    func openMemory(_ id: UUID?) {
        memoryID = id
        surface = .memory
    }
    @Published var historyError = ""
    enum MemoryState { case inactive, locked, opening, ready }
    @Published private(set) var memoryState = MemoryState.inactive
    private static let memoryLog = Logger(subsystem:"local.counterexample.meetings",category:"memory")
    private static let approvedBuild = "memoryUnlockedBuild"
    private var memoryBuild: Data?
    private var lockedStore: HistoryStore?
    private var store: HistoryStore?
    private(set) var historyTask: Task<Void,Never>?
    @Published private var pendingMeetings: [Conversation] = []
    var waitingForMemory: Bool { memoryState == .locked || memoryState == .opening }
    var currentSaved: Bool { retaining && !current.turns.isEmpty && records.contains(current) }
    var waitingToSave: Bool {
        memoryState != .inactive && retaining && !example && !replaying && !current.turns.isEmpty && !currentSaved
    }
    var pendingCount: Int { pendingMeetings.count + (waitingToSave ? 1 : 0) }
    var recallEnabled = false
    private(set) var nextVoice = 1
    @Published var meeting = Meeting()
    @Published var example = false
    @Published var paused = false
    @Published var client: String?
    @Published var callPrompt: String?
    @Published var appointment: Appointment?
    @Published var agenda: [Appointment] = []
    @Published var nextMeeting: MeetingCountdown?
    @Published var meetingCues: [MeetingCue] = []
    @Published var meetingReminder: [Appointment] = []
    @Published var joined: [Occurrence:Date] = [:]
    var nextCallEvent: (occurrence: Occurrence, expires: Date)?
    var detectedEvent: Occurrence?
    var reminded: [Occurrence:Date] = [:]
    var agendaNow: () -> Date = Date.init
    @Published var agendaStatus = ""
    @Published var loadingAgenda = false
    var agendaTask: Task<Void,Never>?
    var agendaRefresh = Date.distantPast
    var readAgenda: (Date) async -> [Appointment]? = { date in
        await Task.detached(priority:.utility) {
            if let remote = try? ConnectedSources.calendar(at:date,upcoming:true) {
                return Appointment.resolvingCalls(remote) { MeetingMonitor.localEvents(at:date,upcoming:true) }
            }
            guard MeetingMonitor.calendarAllowed else { return nil }
            return MeetingMonitor.localEvents(at:date,upcoming:true)
        }.value
    }
    var openMeeting: (URL) -> Bool = { NSWorkspace.shared.open($0) }
    @Published var choices: [Appointment] = []
    @Published var projects: [String] = []
    @Published var project: String?
    @Published var localRoot: URL?
    var repositories: [String] = [] {
        didSet { if oldValue != repositories { prepareHistory() } }
    }
    @Published var contextNote = ""
    @Published var checking = false
    @Published var fetching = false
    @Published var ended = false
    @Published var feedback = ""
    var detector = CallDetector()
    var contextID = UUID()
    var calendarID = UUID()
    var calendarTask: Task<Void,Never>?
    var sourceTask: Task<Void,Never>?
    var manualSources: [(String,String)] = []
    var foundSources: [(String,String)] = []
    private var excludedNotes = 0
    var activeNotes: [(String,String)] { Array(manualSources.dropFirst(excludedNotes)) }
    private var activeSources: [(String,String)] { activeNotes + foundSources }

    func restrictToConversation() {
        importer?.cancel()
        session = UUID()
        excludedNotes = manualSources.count
    }
    var holdContext = false
    var replaying = false
    var callStart = Date()
    var absentSince: Date?
    private(set) var revision = UUID()
    @Published var expanded = false
    @Published var pane = Pane.evidence
    @Published var pinned = true
    @Published var draft = ""
    @Published var alternative: String?
    @Published var refining = false
    @Published var showAlternative = false
    @Published var note = ""
    @Published var modelStatus = ""
    @Published var indexing = false
    @Published var sourceNames: [String] = []
    @Published var input: AudioSource = .both
    @Published var modal: Sheet?
    let audio = Listening()
    private var generation: Task<Void, Never>?
    private var importer: Task<Void, Never>?
    private var session = UUID()

    enum Sheet: String, Identifiable {
        case sources, replay, listen, project
        var id: String { rawValue }
    }
    enum Pane: String, CaseIterable {
        case evidence = "Evidence", transcript = "Transcript", saved = "Saved"
    }
    // Only a new line can bring the panel forward. Earlier ones wait in the list.
    var hasLiveSuggestion: Bool {
        meeting.cue != nil && !(example ? wording : advising ? models.live.spokenLine ?? "" : "").isEmpty
    }

    struct Suggestion: Identifiable {
        let turn: Turn
        let claim: String
        let advice: TurnAdvice
        var id: UUID { turn.id }
    }

    // Everything offered in this meeting, newest first. It clears with the review history.
    var suggestions: [Suggestion] {
        meeting.turns.reversed().compactMap { turn in
            models.live.advice(for:turn.id).flatMap { $0.line == nil ? nil : Suggestion(turn:turn,claim:meeting.statement(endingAt:turn.id),advice:$0) }
        }
    }

    // A spoken point stays up while later speech is reviewed, until it is used, corrected or well past.
    var suggestion: Suggestion? {
        let recent = Set(meeting.turns.suffix(8).filter { $0.speaker != .typed }.map(\.id))
        return suggestions.first {
            $0.id == models.live.turnID || (recent.contains($0.id) && !$0.advice.raised && !$0.advice.retired)
        }
    }

    private var liveTurn: UUID?
    private var liveStarted = Date.distantPast
    // Most reviews finish in under eight seconds. After that, newer speech stops waiting for a stuck one.
    var patience: TimeInterval = 10
    private var reviewWaiting = false

    private func reviewNext() {
        guard reviewWaiting, advising, !models.live.busy else { return }
        refresh(newTurn:true)
    }

    func asked(_ point: Suggestion) {
        guard point.id != models.live.turnID, let line = point.advice.line else { asked(); return }
        meeting.asked(line,about:point.claim)
        models.live.raise(point.id)
        refresh()
    }

    func dismiss(_ point: Suggestion) {
        if point.id == models.live.turnID {
            meeting.dismiss()
            refresh()
        }
        models.live.retire(point.id)
    }

    var wording: String {
        if !example { return advising ? models.live.spokenLine ?? suggestion?.advice.line ?? "" : "" }
        if showAlternative, let alternative { return alternative }
        return meeting.cue?.question ?? ""
    }

    func reset(sample: Bool = false, switching: Bool = false) {
        models.endMeeting()
        audio.stop()
        if waitingToSave { pendingMeetings.append(current) }
        current = Conversation()
        manual = false
        excludedNotes = 0
        nextVoice = 1
        recallEnabled = false
        retaining = true
        if !switching { detector.ignoreCurrent() }
        callPrompt = nil
        cancelLookups()
        client = nil
        detectedEvent = nil
        appointment = nil
        choices = []
        project = nil
        contextNote = ""
        feedback = ""
        ended = false
        manualSources = []
        foundSources = []
        holdContext = false
        replaying = false
        callStart = Date()
        revision = UUID()
        audio.problem = nil
        generation?.cancel()
        importer?.cancel()
        session = UUID()
        meeting = sample ? .example() : Meeting()
        example = sample
        expanded = false
        pane = .evidence
        indexing = false
        sourceNames = []
        note = ""
        draft = ""
        modal = nil
        refresh()
    }

    func submit() {
        if ended { let typed = draft; reset(); draft = typed }
        guard !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let text = draft
        draft = ""
        hear(text)
    }

    func hear(_ text: String, force: Bool = false, speaker: Speaker = .typed, voice: Int? = nil) {
        if meeting.replayPosition > 0 && !example { reset() }
        guard !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return }
        if meeting.turns.isEmpty && client == nil { callStart = Date() }
        let old = meeting.cue?.id
        let exchange = meeting.exchange?.id, open = meeting.exchange
        // Ordinary speech lets the review in flight finish. The newest claim goes next.
        let patient = models.live.busy && Date().timeIntervalSince(liveStarted) < patience && speaker != .typed && speaker != .replay && !Meeting.redirects(text)
        if let voice { nextVoice = max(nextVoice,voice + 1) }
        let preceding = meeting.turns.last?.id
        let previous = suggestion
        meeting.hear(text,force:force,speaker:speaker,voice:voice,wording:wording,advising:advising)
        if let previous, meeting.exchange?.id != exchange, meeting.exchange?.reply == nil,
           meeting.exchange?.question != nil { models.live.raise(previous.id) }
        models.live.prune(to:meeting.turns)
        if retaining && !example, let turn = meeting.turns.last {
            if current.turns.isEmpty {
                current.started = callStart
                if appointment == nil { current.title = current.projectLabel ?? "Meeting" }
            }
            current.turns.append(turn)
            current.updated = Date()
        }
        inferProject(from:text)
        let changed = meeting.cue?.id != old || meeting.exchange?.id != exchange
        let sameThread = open == nil ? meeting.exchange == nil :
            open?.reply != nil && meeting.exchange?.claim == open?.claim && meeting.exchange?.question == open?.question
        if patient, sameThread, models.live.busy {
            reviewWaiting = reviewWaiting || changed
            checkpoint()
            return
        }
        if !changed, models.live.busy, meeting.turns.last?.id != models.live.turnID {
            models.live.cancel()
        }
        defer { if Meeting.redirects(text) || meeting.exchange?.id != exchange { models.live.retire() } }
        if changed {
            if advising, meeting.directExplanation, let preceding, let turn = meeting.cueTurn?.id,
               models.live.explain(from:preceding,for:turn) {
                refresh()
            } else { refresh(newTurn:true) }
        }
        checkpoint()
    }

    func advance() {
        let old = meeting.cue?.id
        meeting.advance()
        if replaying { meeting.prepareLatest() }
        if meeting.cue?.id != old { refresh() }
    }

    func show(_ tab: Pane) {
        if expanded && pane == tab { expanded = false }
        else { pane = tab; expanded = true }
    }

    func reviewLastTurn() {
        guard !ended, !example, !replaying, !meeting.turns.isEmpty else { return }
        guard models.canAdvise else { showingSettings = true; return }
        if folderAccess == .unavailable { folderAccess = .idle }
        models.liveEnabled = true
        meeting.prepareLatest()
        refresh(newTurn:true)
    }

    func asked() {
        meeting.asked(advising ? wording : meeting.cue?.question ?? "")
        models.live.cancel(raised:true)
        refresh()
    }

    var evaluateReply: (Meeting.Exchange, [String]) async throws -> Coach.Reply? = OnDevice.evaluate

    private func assess(_ exchange: Meeting.Exchange) {
        guard exchange.reply != nil, !exchange.resolved else { return }
        let evidence = meeting.cue?.hits.map(\.text) ?? []
        if models.live.busy || models.provider != .apple { return }
        let review = evaluateReply
        refining = true
        generation = Task { [weak self] in
            try? await Task.sleep(for:.milliseconds(180))
            guard !Task.isCancelled else { return }
            let result = try? await review(exchange,evidence)
            guard let self, !Task.isCancelled, self.meeting.exchange?.id == exchange.id else { return }
            self.refining = false
            if let result, Coach.canUse(result,for:exchange) {
                self.meeting.apply(result,to:exchange.id)
            }
        }
    }

    private func capture(_ cue: Cue) {
        if retaining, !example, !replaying, let turn = meeting.cueTurn, current.turns.contains(where:{ $0.id == turn.id }) {
            current.capture(cue,at:turn)
        }
        remember(cue.question)
    }

    func refresh(newTurn: Bool = false) {
        generation?.cancel()
        reviewWaiting = false
        let advisor = models.live
        let awaitingReply = meeting.exchange != nil && meeting.exchange?.reply == nil
        if !awaitingReply && (newTurn || meeting.cue == nil) { advisor.cancel() }
        if advising && newTurn && (meeting.cue != nil || meeting.exchange?.reply != nil) {
            let topic = externalWork ? "" : workClaim
            let subject = meeting.prepareLiveEvidence(for:topic,projects:projects)
            liveTurn = meeting.cueTurn?.id
            liveStarted = Date()
            advisor.advise(models,preview:meetingPreview(automatic:true),material:currentAdvice(subject:subject))
        }
        showAlternative = false
        alternative = nil
        modelStatus = ""
        refining = false
        if advising { return }
        if let exchange = meeting.exchange {
            assess(exchange)
            return
        }
        guard example, let cue = meeting.cue else { return }
        if advisor.busy || models.provider != .apple { return }
        let speaker = meeting.cueTurn?.label(meeting.names) ?? "Others"
        guard OnDevice.ready else {
            modelStatus = "Local rules only. Apple Intelligence is unavailable."
            return
        }
        refining = true
        let context = meeting.context
        let mode = meeting.mode
        generation = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(180))
                let response = try await OnDevice.question(cue: cue, context: context, mode: mode, speaker:speaker)
                guard !Task.isCancelled, let self, self.meeting.cue?.id == cue.id else { return }
                self.refining = false
                if let response, response != cue.question { self.alternative = response; self.remember(response) }
                else { self.modelStatus = "No alternate wording this time." }
            } catch {
                guard !Task.isCancelled, self?.meeting.cue?.id == cue.id else { return }
                self?.refining = false
                self?.modelStatus = "Local model didn’t return a question. Showing the quick check."
            }
        }
    }

    func begin() {
        callPrompt = nil
        if example || ended || meeting.replayPosition > 0 { reset() }
        modal = nil
        routeAudio(input)
        audio.start(input)
    }

    func routeAudio(_ selected: AudioSource) {
        prepareMeetingAI()
        var mapping: [Int:Int] = [:]
        audio.onTurn = { [weak self] source,text,slot in
            guard let self else { return }
            if let slot, mapping[slot] == nil { mapping[slot] = self.nextVoice }
            self.hear(text,speaker:source == .system ? .others : selected == .both ? .you : .room,voice:slot.flatMap { mapping[$0] })
        }
    }

    func startHistory(_ archive: HistoryStore, buildID: Data?) {
        guard memoryState == .inactive else { return }
        lockedStore = archive
        memoryBuild = buildID
        memoryState = .locked
        // The legacy Keychain may show an ACL prompt after an ad hoc update.
        // This marker only suppresses lookups. Keychain still authorizes every read.
        guard let buildID, !buildID.isEmpty, defaults?.data(forKey:Self.approvedBuild) == buildID else { return }
        requestMemory(interactive:false)
    }

    func unlockMemory() { requestMemory(interactive:true) }

    private func requestMemory(interactive: Bool) {
        guard memoryState == .locked, let archive = lockedStore else { return }
        memoryState = .opening
        historyError = ""
        historyTask = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let result = await Task.detached(priority:.userInitiated) {
                Result { try archive.unlock(interactive:interactive) }
            }.value
            guard !Task.isCancelled, let self, self.lockedStore === archive else { return }
            self.historyTask = nil
            switch result {
            case .success(let records):
                self.defaults?.set(self.memoryBuild,forKey:Self.approvedBuild)
                self.installHistory(archive,records:records)
                Self.memoryLog.debug("memory_open ready")
            case .failure(let error):
                self.defaults?.removeObject(forKey:Self.approvedBuild)
                self.memoryState = .locked
                switch error {
                case HistoryStore.Failure.cancelled: self.historyError = "Unlock cancelled."
                case HistoryStore.Failure.locked: self.historyError = "Memory is locked."
                case HistoryStore.Failure.missingKey: self.historyError = "The original Memory key is missing."
                case HistoryStore.Failure.invalidFile: self.historyError = "Saved meetings could not be read."
                default: self.historyError = "Could not open Memory. Check Keychain and disk access."
                }
                Self.memoryLog.notice("memory_open unavailable")
            }
        }
    }

    // For stores whose key is already in memory. load() never accesses Keychain.
    func openHistory(_ archive: HistoryStore) {
        guard memoryState == .inactive else { return }
        do { try installHistory(archive,records:archive.load()) }
        catch { historyError = "Saved meetings could not be read." }
    }

    private func installHistory(_ archive: HistoryStore, records: [Conversation]) {
        self.records = records
        lockedStore = nil
        store = archive
        memoryState = .ready
        retryPendingSaves()
        if recallEnabled { updateRecall() }
    }

    func retryPendingSaves() {
        guard let store else { return }
        historyError = store.unreadable > 0 ? "\(store.unreadable) meetings couldn’t be opened." : ""
        let pending = pendingMeetings
        pendingMeetings = []
        for record in pending where !write(record) { pendingMeetings.append(record) }
        checkpoint()
    }

    // The saved copy can predate a failed checkpoint. Edit the latest snapshot.
    func editableRecord(_ id: UUID) -> Conversation? {
        pendingMeetings.first { $0.id == id } ?? records.first { $0.id == id }
    }

    @discardableResult
    func write(_ record: Conversation) -> Bool {
        guard let store else { return false }
        let pending = pendingMeetings.firstIndex { $0.id == record.id }
        do {
            try store.save(record)
            if let pending { pendingMeetings.remove(at:pending) }
            if pendingMeetings.isEmpty && store.unreadable == 0 { historyError = "" }
            if let index = records.firstIndex(where:{ $0.id == record.id }) { records[index] = record }
            else { records.insert(record,at:0) }
            return true
        } catch {
            if let pending { pendingMeetings[pending] = record }
            historyError = "Couldn’t save meeting history. Check disk space and folder access."
            Self.memoryLog.error("memory_save failed")
            return false
        }
    }

    func checkpoint() {
        guard retaining, !example, !replaying, !current.turns.isEmpty else { return }
        current.saved = meeting.saved
        current.names = meeting.names
        if records.first(where:{ $0.id == current.id }) != current { write(current) }
    }

    func remember(_ question: String) {
        guard retaining, !example, !replaying, !current.turns.isEmpty else { return }
        if !current.questions.contains(question) { current.questions.append(question) }
        checkpoint()
    }

    func bookmark(_ question: String) {
        if let cue = meeting.cue, cue.question == question, !question.isEmpty { capture(cue) }
        if meeting.saved.contains(question) { meeting.unsave(question) }
        else { meeting.save(question); notify("Saved") }
        checkpoint()
    }

    func invalidateReviews() {
        models.live.withdraw()
        check.invalidateEvidence()
    }

    func rename(_ id: UUID, voice: Int, name: String) {
        invalidateReviews()
        let clean = String(name.split(whereSeparator:\.isWhitespace).joined(separator:" ").prefix(48))
        if id == current.id {
            meeting.names[voice] = clean.isEmpty ? nil : clean
            current.names = meeting.names
            checkpoint()
            refresh()
        } else if var record = editableRecord(id) {
            record.names[voice] = clean.isEmpty ? nil : clean
            if write(record) { updateRecall() }
        }
    }

    func assign(_ id: UUID, turn: UUID, voice: Int?) {
        invalidateReviews()
        if id == current.id {
            if let voice { nextVoice = max(nextVoice,voice + 1) }
            meeting.assign(turn,voice:voice)
            if let i = current.turns.firstIndex(where:{ $0.id == turn }) { current.turns[i].voice = voice }
            checkpoint()
            refresh()
        } else if var record = editableRecord(id),
                  let i = record.turns.firstIndex(where:{ $0.id == turn }) {
            record.turns[i].voice = voice
            if write(record) { updateRecall() }
        }
    }

    func deleteMeeting(_ id: UUID) {
        guard let store else { return }
        do {
            try store.remove(id)
            pendingMeetings.removeAll { $0.id == id }
            if pendingMeetings.isEmpty && store.unreadable == 0 { historyError = "" }
            invalidateReviews()
            records.removeAll { $0.id == id }
            if id == current.id {
                retaining = false
                current.turns = []
                current.challenges = nil
                current.questions = []
                current.saved = []
            }
            updateRecall()
        } catch { historyError = "Couldn’t delete this meeting." }
    }

    func copy(_ value: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        notify("Copied")
    }

    func notify(_ text: String) {
        note = text
        Task {
            try? await Task.sleep(for: .seconds(2))
            if note == text { note = "" }
        }
    }

    // Read only explicitly selected regular files, with a bound on total work.
    func pickFiles() {
        let panel = NSOpenPanel()
        panel.title = "Add reference material"
        panel.message = "Select UTF-8 notes, CSV exports or source files. Up to 1 MB per file. Avoid sensitive data."
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.plainText, .sourceCode, .commaSeparatedText, .json, .text]
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        guard urls.count <= 12 else { audio.problem = "Choose up to 12 files at once."; return }
        let current = session
        indexing = true
        importer = Task {
            let result = await Task.detached(priority: .userInitiated) {
                urls.compactMap { url -> (String, String)? in
                    guard !url.lastPathComponent.hasPrefix("."),
                          let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
                          info.isRegularFile == true, info.isSymbolicLink == false,
                          let size = info.fileSize, size > 0, size <= 1_000_000,
                          let content = try? String(contentsOf: url, encoding: .utf8),
                          !content.utf8.contains(0) else { return nil }
                    return (url.lastPathComponent, content)
                }
            }.value
            guard session == current else { return }
            await attach(result, requested: urls.count)
        }
    }

    func addNote(_ text: String, name: String) {
        indexing = true
        let current = session
        importer = Task {
            guard current == session else { return }
            await attach([(name, text)], requested: 1)
        }
    }

    private func attach(_ files: [(String,String)], requested: Int) async {
        if excludedNotes > 0 {
            manualSources = activeNotes
            excludedNotes = 0
        }
        let existing = manualSources.count
        var count = manualSources.reduce(0) { $0 + $1.1.components(separatedBy:"\n").count }
        for (name, text) in files {
            let lines = text.components(separatedBy:"\n").count
            guard !manualSources.contains(where: { $0.0 == name }), text.utf8.count <= 1_000_000,
                  lines + count <= 12_000, !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { continue }
            manualSources.append((name,text))
            count += lines
        }
        let added = manualSources.count - existing
        if added > 0 {
            expanded = true
            pane = .evidence
            notify("Added \(added)")
        }
        if added != requested { audio.problem = "Use unique names and readable text up to 1 MB each and 12,000 lines total." }
        rebuild()
    }

    func updateRecall() {
        let available = records.filter { $0.id != current.id }
        let before = min(appointment?.start ?? callStart,callStart)
        meeting.recall = Recall(available,scope:recallEnabled ? current.project : nil,before:before)
        sourceNames = activeSources.map(\.0) + meeting.recall.sources
        if meeting.cue != nil {
            meeting.reconsider()
            refresh()
        } else if let turn = meeting.turns.last, meeting.recall.suggest(turn.text) != nil {
            meeting.reconsider()
            refresh()
        }
    }

    func rebuild() {
        let token = UUID()
        revision = token
        let files = activeSources
        sourceNames = files.map(\.0) + meeting.recall.sources
        indexing = !files.isEmpty
        if files.isEmpty {
            install(Coach())
            return
        }
        Task {
            let result = await Task.detached(priority:.userInitiated) {
                var coach = Coach()
                for (name,file) in files {
                    guard coach.items.count < 12000 else { break }
                    let body = file.components(separatedBy:"\n").prefix(12000-coach.items.count).joined(separator:"\n")
                    coach.add(body,source:name)
                }
                return coach
            }.value
            guard revision == token else { return }
            install(result)
        }
    }

    private func install(_ coach: Coach) {
        indexing = false
        meeting.coach = coach
        if meeting.cue != nil { meeting.reconsider(); refresh() }
    }

    func clearSources(keepManual: Bool = false) {
        models.live.withdraw()
        cancelLookups()
        if !keepManual {
            importer?.cancel()
            session = UUID()
            manualSources = []
            excludedNotes = 0
        }
        project = nil
        meeting.coach = Coach()
        foundSources = []
        feedback = ""
        contextNote = "Automatic sources off for this meeting"
        holdContext = true
        recallEnabled = false
        updateRecall()
        rebuild()
    }
}
