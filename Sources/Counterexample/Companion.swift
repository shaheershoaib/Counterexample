import AppKit
import Engine
import Foundation

extension Desk {
    func chooseFolder() {
        if localRoot != nil {
            localRoot = nil
            clearSources()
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
        !example && !replaying && !paused && modal == nil && (ended || (meeting.history.isEmpty && draft.isEmpty &&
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
                if !paused { observe(signal, now:Date()) }
            }
            do { try await Task.sleep(for:.seconds(3)) } catch { return }
        }
    }

    func observe(_ signal: String?, now: Date) {
        if client != nil {
            if signal == nil { absentSince = absentSince ?? now } else { absentSince = nil }
            if let absentSince, now.timeIntervalSince(absentSince) >= 9 {
                finishCall()
                detector = CallDetector()
                return
            }
            if let appointment, now >= appointment.end {
                finishCall()
                detector = CallDetector()
                return
            }
        }
        switch detector.sample(signal,at:now) {
        case .started(let source):
            if client != nil { finishCall() }
            guard readyForDetection else {
                feedback = "Call detected. Your current session is unchanged."
                return
            }
            if ended { reset(switching:true) }
            absentSince = nil
            client = source
            callStart = now
            checkCalendar()
        case .ended:
            if client != nil { finishCall() }
        case nil: break
        }
    }

    func finishCall() {
        audio.stop(keepLast:false)
        if modal == .listen { modal = nil }
        meeting.dismiss()
        refresh()
        clearSources()
        appointment = nil
        choices = []
        client = nil
        ended = true
        cancelLookups()
        feedback = "Call ended. Copy saved questions before the next call."
    }

    func cancelLookups() {
        calendarID = UUID()
        contextID = UUID()
        sourceTask?.cancel()
        calendarTask?.cancel()
        checking = false
        fetching = false
    }

    func checkCalendar() {
        guard !checking, !example, !replaying else { return }
        let token = UUID(), now = Date()
        calendarID = token
        checking = true
        feedback = ""
        choices = []
        calendarTask = Task {
            let (events,online) = await Task.detached(priority:.utility) {
                let remote = try? ConnectedSources.calendar(at:now)
                return (remote ?? MeetingMonitor.localEvents(at:now),remote != nil)
            }.value
            guard token == calendarID else { return }
            checking = false
            let matches = Appointment.current(events,at:now)
            if matches.count == 1, let event = matches.first {
                selectEvent(event)
            } else if matches.count > 1 {
                choices = matches
                feedback = "Overlapping meetings. Choose one to load its context."
            } else {
                feedback = online ? "No current calendar meeting." : "Calendar unavailable. You can still use project context."
                if !meeting.history.isEmpty { inferProject(from:meeting.history.suffix(2).joined(separator:" ")) }
            }
        }
    }

    func selectEvent(_ event: Appointment) {
        appointment = event
        choices = []
        feedback = ""
        if meeting.history.isEmpty {
            meeting.mode = event.title.range(of:#"(?i)\b(demo|walkthrough|review|uat)\b"#,options:.regularExpression) == nil ? .discovery : .demo
        }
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
        if let project = MeetingContext.match(title,projects:projects) { return project }
        let keys = Set(projects.compactMap(MeetingContext.key))
        return MeetingContext.match(title,projects:Array(keys))
    }

    func inferProject(from text: String) {
        guard !example, !replaying, !checking, !ended, !paused, !holdContext,
              choices.isEmpty, project == nil, !fetching else { return }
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
        cancelLookups()
        let token = contextID
        holdContext = !automatic
        project = name
        feedback = ""
        foundSources = []
        if !automatic { appointment = nil; choices = [] }
        if let event = appointment {
            let text = MeetingContext.agenda(event)
            foundSources.append(("Calendar · " + event.title,text))
        }
        // Immediately withdraw stale evidence, even while re-indexing manual notes.
        meeting.coach = Coach()
        if meeting.cue != nil { meeting.reconsider(); refresh() }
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
            if foundSources.isEmpty { contextNote = "No matching sources found" }
        }
    }

    func startReplay(_ text: String) {
        audio.stop(keepLast:false)
        cancelLookups()
        replaying = true
        client = nil
        meeting.queue(text)
        advance()
    }
}
