import AppKit
import Engine
import Foundation
import OSLog

private let agendaLog = Logger(subsystem:"local.counterexample.meetings",category:"calendar")

extension Desk {
    static func localScope(_ name: String) -> String {
        "custom:" + name.split(whereSeparator:\.isWhitespace).joined(separator:" ").lowercased()
    }

    var customProjects: [String] {
        Array(Set(records.compactMap(\.project).filter { $0.hasPrefix("custom:") }
            .map { String($0.dropFirst(7)) })).sorted()
    }

    // Archived names may veto an ambiguous match, never start a provider lookup.
    private var knownProjects: [String] {
        let archived = records.compactMap(\.project).compactMap { scope -> String? in
            if scope.hasPrefix("github:") { return scope.split(separator:"/").last.map(String.init) }
            if scope.hasPrefix("local:") { return String(scope.dropFirst(6)) }
            return nil
        }
        return Array(Set(projects.map { $0.lowercased() } + archived))
    }

    var availableScopes: [String] {
        let known = projects.compactMap { MeetingContext.scope($0,projects:projects,repositories:repositories) }
        return Set(known + records.compactMap(\.project)).sorted()
    }

    func setLocalProject(_ name: String) {
        let scope = Self.localScope(name)
        guard scope.count > 7 else { return }
        move(current.id,to:scope)
    }

    func move(_ id: UUID, to scope: String?) {
        invalidateReviews()
        if id == current.id {
            if current.project != scope { models.liveEnabled = false }
            clearSources(keepManual:true)
            current.project = scope
            contextNote = scope == nil ? "Local history unlinked" : "Using local meeting history"
            recallEnabled = scope != nil && !ended
            updateRecall()
            checkpoint()
        } else if var record = records.first(where:{ $0.id == id }) {
            record.project = scope
            if write(record) { updateRecall() }
        }
    }

    // A manually named project never authorizes a connected lookup.
    func linkLocalMatch(_ title: String) -> Bool {
        let terms = title.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator:" ")
        let matches = customProjects.filter { project in
            let key = project.split { !$0.isLetter && !$0.isNumber }.joined(separator:" ")
            return key.count >= 3 && (" " + terms + " ").contains(" " + key + " ")
        }
        guard !matches.isEmpty else { return false }
        if matches.count == 1, let match = matches.first,
           MeetingContext.key(for:match) != nil,
           MeetingContext.identifiers(in:title,projects:knownProjects).isEmpty {
            setLocalProject(match)
        } else {
            move(current.id,to:nil)
            feedback = "Several projects match. Select one to link meeting history."
        }
        return true
    }

    func chooseFolder() {
        if localRoot != nil {
            localRoot = nil
            check.invalidateEvidence()
            if !idle { clearSources() }
            updateCatalog([])
            return
        }
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        picker.prompt = "Include projects"
        picker.message = "Choose a parent folder. Only matched project guides and Markdown notes will be read."
        guard picker.runModal() == .OK, let root = picker.url else { return }
        localRoot = root
        Task {
            let names = await Task.detached { MeetingContext.projects(root:root) }.value
            guard localRoot == root else { return }
            updateCatalog(names)
            if let project { selectProject(project) }
        }
    }

    var readyForDetection: Bool {
        !example && !replaying && !paused && modal == nil && (ended || (!manual && meeting.history.isEmpty && draft.isEmpty &&
          manualSources.isEmpty && project == nil && audio.status == nil && !holdContext))
    }

    func monitor() async {
        Task {
            repositories = await Task.detached(priority:.utility) { ConnectedSources.catalog() }.value
            updateCatalog(projects)
            if let event = appointment, !holdContext, project == nil { selectEvent(event) }
            else if let turn = meeting.history.last { inferProject(from:turn) }
        }
        while !Task.isCancelled {
            if !paused {
                let signal = await Task.detached(priority:.utility) { MeetingMonitor.activeClient() }.value
                if !paused {
                    let now = agendaNow()
                    observe(signal,now:now)
                    if now >= agendaRefresh { refreshAgenda(now) }
                    advanceAgenda(at:now)
                }
            }
            do { try await Task.sleep(for:.seconds(3)) } catch { return }
        }
    }

    func dismissPrompt() {
        callPrompt = nil
        if client == nil { detector.ignoreCurrent() }
    }

    func openDetectedCall() {
        guard let source = callPrompt, !paused, audio.status == nil else { return }
        if client == nil {
            reset(switching:true)
            attachCall(source,now:agendaNow())
        }
        surface = .live
        callPrompt = nil
        modal = .listen
    }

    private func attachCall(_ source: String, now: Date) {
        client = source
        callStart = now
        detectedEvent = openedMeeting(at:now)
        nextCallEvent = nil
        checkCalendar()
    }

    func observe(_ signal: String?, now: Date) {
        guard !paused else { return }
        if client != nil || callPrompt != nil {
            if signal == nil { absentSince = absentSince ?? now } else { absentSince = nil }
            if let absentSince, now.timeIntervalSince(absentSince) >= 9 {
                if client != nil { finishCall() }
                callPrompt = nil
                self.absentSince = nil
                detector = CallDetector()
                return
            }
            if client != nil, let appointment, now >= appointment.end {
                finishCall()
                detector = CallDetector()
                return
            }
        }
        switch detector.sample(signal,at:now) {
        case .started(let source):
            if client != nil { finishCall() }
            guard audio.status == nil else { return }
            guard readyForDetection else {
                callPrompt = source
                return
            }
            if ended { reset(switching:true) }
            absentSince = nil
            callPrompt = source
            attachCall(source,now:now)
        case .ended:
            if client != nil { finishCall() }
        case nil: break
        }
    }

    func finishCall() {
        detectedEvent = nil
        models.liveEnabled = false
        callPrompt = nil
        audio.stop()
        if modal == .listen { modal = nil }
        if manual || !draft.isEmpty {
            // Detach the call without closing a typed session that began inside it.
            client = nil
            absentSince = nil
            choices = []
            if appointment != nil {
                appointment = nil
                clearSources(keepManual:true)
            } else { cancelLookups() }
            feedback = "Call ended. You can keep typing."
            return
        }
        meeting.dismiss()
        refresh()
        clearSources()
        appointment = nil
        choices = []
        client = nil
        ended = true
        cancelLookups()
        feedback = retaining && !current.turns.isEmpty && historyError.isEmpty ? "Call ended. Open Memory to review it." : "Call ended."
    }

    func cancelLookups() {
        calendarID = UUID()
        contextID = UUID()
        sourceTask?.cancel()
        calendarTask?.cancel()
        checking = false
        fetching = false
    }

    func refreshAgenda(_ date: Date = Date()) {
        guard !paused, !loadingAgenda else { return }
        loadingAgenda = true
        agendaRefresh = date.addingTimeInterval(300)
        agendaTask = Task { [weak self,readAgenda] in
            guard !Task.isCancelled else { return }
            let events = await readAgenda(date)
            guard let self, !Task.isCancelled, !self.paused else { return }
            self.loadingAgenda = false
            let now = self.agendaNow()
            let available = events != nil && now < self.agendaRefresh
            self.agenda = available ? Appointment.schedule(events ?? [],at:now,grace:Appointment.joinGrace) : []
            self.agendaStatus = !available ? "Calendar unavailable. Check your calendar connection." :
                self.agenda.isEmpty ? "No meetings in the next 24 hours." : ""
            self.advanceAgenda(at:now)
        }
    }

    func advanceAgenda(at now: Date) {
        guard !paused else { return }
        if joined.values.contains(where:{ $0 <= now }) { joined = joined.filter { $0.value > now } }
        reminded = reminded.filter { $0.value > now }
        let visible = agenda.filter { now < $0.end || ($0.actionURL != nil && now < $0.end + Appointment.joinGrace) }
        if visible.count != agenda.count {
            agenda = visible
            if agenda.isEmpty { agendaStatus = "No meetings in the next 24 hours." }
        }
        if !choices.isEmpty {
            let valid = choices.filter { $0.start <= now && now < $0.end && agenda.contains($0) }
            if valid != choices {
                choices = valid
                feedback = valid.isEmpty ? "The calendar changed. Check it again." : "Choose a meeting to load its context."
            }
        }
        if let nextCallEvent, now >= nextCallEvent.expires { self.nextCallEvent = nil }
        let next = agenda.first { $0.start > now }.map { event in
            MeetingCountdown(event:event,minutes:Int(ceil(event.start.timeIntervalSince(now) / 60)))
        }
        if next != nextMeeting { nextMeeting = next }
        let cues = agenda.compactMap { event -> MeetingCue? in
            guard event.start <= now + 120 else { return nil }
            return MeetingCue(event:event,phase:now < event.start ? .soon : now < event.end ? .current : .recent)
        }.sorted { $0.priority < $1.priority }
        if cues != meetingCues { meetingCues = cues }
        let soon = cues.filter { $0.phase == .soon && joined[Occurrence($0.event)] == nil }.map(\.event)
        if meetingReminder.contains(where:{ !soon.contains($0) }) { meetingReminder = [] }
        guard !loadingAgenda, now < agendaRefresh else { return }
        let due = soon.filter { reminded[Occurrence($0)] == nil }
        if !due.isEmpty {
            for event in due { reminded[Occurrence(event)] = event.end + Appointment.joinGrace }
            meetingReminder = due
            agendaLog.debug("meeting_reminder count=\(due.count)")
        }
    }

    func stopAgenda() {
        agendaTask?.cancel()
        agendaTask = nil
        agendaRefresh = .distantPast
        loadingAgenda = false
        agenda = []
        choices = []
        nextCallEvent = nil
        detectedEvent = nil
        nextMeeting = nil
        meetingCues = []
        meetingReminder = []
        agendaStatus = ""
    }

    func joinLabel(_ event: Appointment) -> String? {
        guard event.joinURL != nil else { return event.inviteURL == nil ? nil : "Open invite" }
        return joined[Occurrence(event)] == nil ? "Join" : "Rejoin"
    }

    func join(_ event: Appointment) {
        let now = agendaNow()
        guard !paused, !loadingAgenda, now < agendaRefresh, agenda.contains(event),
              now < event.end + Appointment.joinGrace, let url = event.actionURL else {
            agendaLog.debug("meeting_open rejected")
            return
        }
        guard openMeeting(url) else {
            agendaStatus = event.joinURL == nil ? "Could not open the calendar invite." : "Could not open the meeting link."
            agendaLog.error("meeting_open failed")
            return
        }
        agendaStatus = ""
        guard event.joinURL != nil else {
            if meetingReminder == [event] { meetingReminder = [] }
            agendaLog.debug("calendar_invite opened")
            return
        }
        joined[Occurrence(event)] = event.end + Appointment.joinGrace
        // Keep the current call intact. Only the next detection may use this choice.
        // Detection can arrive several polls after the link itself expires.
        nextCallEvent = (Occurrence(event),now + 300)
        if checking {
            calendarID = UUID()
            calendarTask?.cancel()
            checking = false
        }
        choices = []
        advanceAgenda(at:now)
    }

    private func openedMeeting(at date: Date) -> Occurrence? {
        guard let pending = nextCallEvent, date < pending.expires else { return nil }
        return pending.occurrence
    }

    func checkCalendar() {
        guard !checking, !example, !replaying else { return }
        let token = UUID(), now = agendaNow()
        calendarID = token
        checking = true
        feedback = ""
        choices = []
        calendarTask = Task {
            guard !Task.isCancelled else { return }
            if !paused {
                if now >= agendaRefresh { refreshAgenda(now) }
                await agendaTask?.value
            }
            guard !Task.isCancelled else { return }
            let events = paused ? (await readAgenda(now) ?? []) : agenda
            let online = !events.isEmpty || agendaStatus.hasPrefix("No meetings")
            guard token == calendarID else { return }
            checking = false
            let expected = client == nil ? openedMeeting(at:agendaNow()) : detectedEvent ?? appointment.map(Occurrence.init)
            let matches = Appointment.current(events,at:agendaNow()).filter {
                expected == nil || Occurrence($0) == expected
            }
            if matches.count == 1, let event = matches.first {
                applyEvent(event)
            } else if matches.count > 1 {
                choices = matches
                feedback = "Overlapping meetings. Choose one to load its context."
            } else if expected != nil {
                feedback = "The meeting you opened has no current calendar entry."
            } else {
                feedback = online ? "No current calendar meeting." : "Calendar unavailable. You can still use project context."
                if !meeting.history.isEmpty { inferProject(from:meeting.history.suffix(2).joined(separator:" ")) }
            }
        }
    }

    func selectEvent(_ event: Appointment) {
        let now = agendaNow()
        guard event.start <= now, now < event.end, !loadingAgenda else { return }
        if paused {
            guard choices.contains(event) else { return }
        } else if agendaRefresh != .distantPast {
            guard now < agendaRefresh, agenda.contains(event) else { return }
        }
        applyEvent(event)
    }

    private func applyEvent(_ event: Appointment) {
        appointment = event
        if client != nil { joined[Occurrence(event)] = event.end + Appointment.joinGrace }
        choices = []
        feedback = ""
        if meeting.history.isEmpty {
            meeting.mode = event.title.range(of:#"(?i)\b(demo|walkthrough|review|uat)\b"#,options:.regularExpression) == nil ? .discovery : .demo
        }
        current.title = event.title
        if linkLocalMatch(event.title) { return }
        if MeetingContext.identifiers(in:event.title,projects:projects).count > 1 {
            selectProject(nil)
            feedback = "Several projects match. Choose one to use its sources."
            return
        }
        selectProject(match(event.title),automatic:true)
    }

    func updateCatalog(_ local: [String]) {
        let remote = repositories.compactMap { $0.split(separator:"/").last.map(String.init) }
        projects = Array(Set(local + remote)).filter { $0.lowercased() != "counterexample" }.sorted()
    }

    // A shared client stem can select a channel, but cannot pick between two folders.
    func match(_ title: String) -> String? {
        if let project = MeetingContext.match(title,projects:projects) {
            let candidates = knownProjects + customProjects
            guard MeetingContext.match(title,projects:candidates) == project.lowercased() else { return nil }
            return project
        }
        let keys = Set(projects.compactMap(MeetingContext.key))
        guard let stem = MeetingContext.match(title,projects:Array(keys)),
              !projects.contains(where:{ $0.lowercased() == stem }) else { return nil }
        return stem
    }

    func inferProject(from text: String) {
        guard !example, !replaying, !checking, !ended, !paused, !holdContext,
              choices.isEmpty, project == nil, !fetching, !externalWork, !WorkEvidence.external(text) else { return }
        if linkLocalMatch(text) { return }
        if let name = match(text) { selectProject(name,automatic:true) }
    }

    func origins(for folders: [String]) -> [String] {
        let permitted = Set(folders.map { $0.lowercased() })
        return repositories.filter { path in
            guard let leaf = path.split(separator:"/").last else { return false }
            return permitted.contains(leaf.lowercased())
        }
    }

    func selectProject(_ name: String?, automatic: Bool = false) {
        if project != name || !automatic { models.live.withdraw() }
        if project != name && !(automatic && project == nil) { models.liveEnabled = false }
        cancelLookups()
        let token = contextID
        holdContext = !automatic
        if !automatic && name == nil { restrictToConversation() }
        project = name
        current.project = MeetingContext.scope(name,projects:projects,repositories:repositories)
        recallEnabled = current.project != nil && !ended
        checkpoint()
        feedback = ""
        foundSources = []
        if !automatic { appointment = nil; choices = [] }
        if let event = appointment {
            let text = MeetingContext.agenda(event)
            foundSources.append(("Calendar · " + event.title,text))
        }
        // Immediately withdraw stale evidence, even while re-indexing manual notes.
        meeting.coach = Coach()
        updateRecall()
        rebuild()
        guard let name, let key = MeetingContext.key(for:name) else {
            contextNote = automatic ? "Meeting agenda only" : "Automatic sources off for this meeting"
            return
        }
        let folders = projects.contains(name) ? [name] : projects.filter { MeetingContext.key(for:$0) == key }
        let catalog = projects
        let root = localRoot
        let origins = origins(for:folders)
        let before = min(appointment?.start ?? callStart,callStart)
        contextNote = automatic ? (appointment == nil ? "Matched the conversation" : "Matched the meeting title") : "Selected manually"
        fetching = true
        sourceTask = Task {
            let (local,repos) = await Task.detached(priority:.utility) {
                let docs = root.flatMap { folders.count == 1 ? MeetingContext.documents(project:name,root:$0) : nil } ?? []
                let local = root.map { MeetingContext.repositories(folders,root:$0) } ?? []
                return (docs,ConnectedSources.unambiguous(local.isEmpty ? origins : local))
            }.value
            guard contextID == token else { return }
            if !local.isEmpty { foundSources += local; rebuild() }
            let worker = Task.detached(priority:.utility) {
                try? ConnectedSources.research(key:key,before:before,repositories:repos,projects:catalog)
            }
            let result = await withTaskCancellationHandler(operation: { await worker.value }, onCancel:{ worker.cancel() })
            guard token == contextID else { return }
            fetching = false
            guard let result else { feedback = "Online sources unavailable. Local context is still active."; return }
            let online = result.documents.enumerated().map { index, pair in
                (pair.0 + " · " + String(index+1),pair.1)
            }
            if !online.isEmpty { foundSources += online; rebuild() }
            if !result.unavailable.isEmpty { feedback = "Unavailable: " + result.unavailable.joined(separator:", ") }
            if sourceNames.isEmpty { contextNote = "No matching sources found" }
        }
    }

    func startReplay(_ text: String) {
        let sources = activeNotes
        reset()
        manualSources = sources
        holdContext = true
        rebuild()
        replaying = true
        client = nil
        meeting.queue(text)
        advance()
    }
}
