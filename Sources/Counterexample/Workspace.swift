import AppKit
import SwiftUI
import Engine

private struct FloatWindow: NSViewRepresentable {
    var pin: Bool
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            window.level = pin ? .floating : .normal
            window.collectionBehavior = pin ? [.canJoinAllSpaces, .fullScreenAuxiliary] : [.managed]
            window.isMovableByWindowBackground = true
        }
    }
}

extension Font {
    static let readingTitle = Font.system(size:25,weight:.medium,design:.serif)
    static let questionTitle = Font.system(size:23,weight:.medium,design:.serif)
    static let readingBody = Font.system(size:14)
}

struct Workspace: View {
    static let panelWidth: CGFloat = 536
    @ObservedObject var liveRun: ReviewRun
    @State private var readingHeight: CGFloat = 245
    @ObservedObject var desk: Desk
    @State private var showingAgenda = false
    @State private var confirmReset = false
    @State private var confirmSwitch = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var ink: Color {
        scheme == .dark ? Color(red: 0.5, green: 0.88, blue: 0.77) : Color(red: 0.02, green: 0.38, blue: 0.33)
    }

    @ObservedObject var audio: Listening

    init(desk: Desk) {
        self.desk = desk
        self.audio = desk.audio
        self.liveRun = desk.models.live
    }

    var body: some View {
        VStack(spacing:0) {
            header
            Divider()
            if let cue = desk.meetingCues.first, desk.surface != .live || !desk.idle {
                HStack(spacing:10) {
                    Label(cue.phase.rawValue,systemImage:"calendar.badge.clock")
                        .foregroundStyle(ink).fixedSize()
                    Text(cue.event.title).lineLimit(1).help(cue.event.title)
                    Spacer(minLength:0)
                    if desk.meetingCues.count > 1 {
                        Button("\(desk.meetingCues.count - 1) more") { showingAgenda = true }
                            .buttonStyle(.borderless).fixedSize()
                    }
                    MeetingAction(desk:desk,event:cue.event)
                }.font(.callout.weight(.medium)).padding(.horizontal,18).frame(height:40)
                Divider()
            }
            if let call = desk.callPrompt, audio.status == nil {
                HStack(spacing:10) {
                    Image(systemName:"phone.fill").foregroundStyle(ink)
                    VStack(alignment:.leading,spacing:2) {
                        Text(call + " call detected").font(.headline)
                        Text(desk.manual && desk.client == nil ? "Close the typed meeting and switch?" : "Audio is off").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(desk.manual && desk.client == nil ? "Keep typing" : "Dismiss") { desk.dismissPrompt() }
                    Button(desk.client == nil ? "Switch to live…" : "Listen…") {
                        if desk.client == nil { confirmSwitch = true }
                        else { desk.openDetectedCall() }
                    }.buttonStyle(.borderedProminent)
                }.padding(.horizontal,18).padding(.vertical,12).background(ink.opacity(0.08))
                Divider()
            } else if desk.surface != .live && (audio.status != nil || desk.client != nil) {
                HStack {
                    Label(audio.status != nil ? "Listening · \(audio.status ?? "")" : "Call detected",systemImage:"waveform")
                    Spacer()
                    if audio.status != nil { Button("Stop") { audio.stop() } }
                    Button("Return to Live") { desk.surface = .live }
                }.font(.callout).padding(.horizontal,18).padding(.vertical,9)
                Divider()
            }
            switch desk.surface {
            case .live: live
            case .check: CheckView(desk:desk,check:desk.check,models:desk.models,run:desk.models.checkRun)
            case .memory: HistoryView(desk:desk)
            }
        }
        .background(Color(nsColor:.windowBackgroundColor))
        .frame(width:desk.surface == .memory ? 844 : Self.panelWidth)
        .background(FloatWindow(pin:desk.pinned))
        .tint(ink)
        .sheet(isPresented:$desk.showingSettings) { AdvisorSettings(desk:desk,settings:desk.models) }
        .sheet(item:$desk.modal) { kind in EntrySheet(desk:desk,kind:kind) }
        .confirmationDialog("Switch to the detected call?",isPresented:$confirmSwitch,titleVisibility:.visible) {
            Button("End current session and switch",role:.destructive) { desk.openDetectedCall() }
            Button("Keep current session",role:.cancel) { desk.dismissPrompt() }
        } message: {
            Text(desk.waitingToSave ? "Save this meeting from Memory before quitting. Your draft will be cleared." : "Saved meetings stay in Memory. Unsaved text and drafts will be cleared. You can choose whether to listen next.")
        }
        .confirmationDialog("End this meeting?",isPresented:$confirmReset,titleVisibility:.visible) {
            Button("End meeting",role:.destructive) { desk.reset() }
            Button("Cancel",role:.cancel) {}
        } message: {
            if desk.waitingToSave {
                Text("Listening will stop. Save this meeting from Memory before quitting. Your draft will be cleared.")
            } else {
                Text(desk.currentSaved ? "Listening will stop. Saved meetings stay in Memory until you delete them." : "Listening will stop. Unsaved text and questions will be cleared.")
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration:0.18),value:desk.expanded)
        .fixedSize(horizontal:false,vertical:true)
    }

    private var header: some View {
        HStack(spacing:14) {
            HStack(spacing:2) {
                ForEach(Desk.Surface.allCases,id:\.self) { tab in
                    Button { desk.surface = tab } label: {
                        Label(tab.rawValue,systemImage:tab.icon)
                            .font(.system(size:13,weight:desk.surface == tab ? .semibold : .regular))
                            .foregroundStyle(desk.surface == tab ? Color.primary : .secondary)
                            .padding(.horizontal,11).frame(height:30)
                            .background(desk.surface == tab ? Color.primary.opacity(0.09) : .clear,in:Capsule())
                            .contentShape(Capsule())
                    }.buttonStyle(.plain).accessibilityAddTraits(desk.surface == tab ? .isSelected : [])
                }
            }
            Spacer(minLength:2)
            if !desk.note.isEmpty { Text(desk.note).font(.caption).foregroundStyle(ink).lineLimit(1) }
            Button { showingAgenda.toggle() } label: {
                Image(systemName:"calendar")
            }.buttonStyle(.borderless).help("Upcoming meetings").accessibilityLabel("Upcoming meetings")
                .popover(isPresented:$showingAgenda) { Upcoming(desk:desk).padding(18).frame(width:420) }
            Button { desk.showingSettings = true } label: {
                Image(systemName:"gearshape")
            }.buttonStyle(.borderless).help("AI settings").accessibilityLabel("AI settings")
                .keyboardShortcut(",",modifiers:.command)
            Button { desk.pinned.toggle() } label: {
                Image(systemName:desk.pinned ? "pin.fill" : "pin").foregroundStyle(desk.pinned ? ink : .secondary)
            }.buttonStyle(.borderless).help(desk.pinned ? "Unpin window" : "Keep on top")
                .accessibilityLabel(desk.pinned ? "Unpin window" : "Keep on top")
            Menu {
                Button(desk.paused ? "Resume call detection" : "Pause call detection") { desk.toggleDetection() }
                Button("Check calendar") { desk.surface = .live; desk.checkCalendar() }
                    .disabled(desk.checking || desk.example || desk.replaying || desk.ended)
                Button(desk.localRoot == nil ? "Include local projects…" : "Disconnect local projects") { desk.chooseFolder() }
                Toggle("Open at login",isOn:Binding(get:{ desk.opensAtLogin },set:{ _ in desk.toggleLogin() }))
                Divider()
                Button("Show Memory") { desk.surface = .memory }.keyboardShortcut("h",modifiers:[.command,.shift])
                if desk.idle {
                    Button("Start a typed meeting") { desk.surface = .live; desk.manual = true }
                    Button("Practice with an example") { desk.surface = .live; desk.reset(sample:true) }
                }
                if desk.canReplay {
                    Button("Replay transcript…") { desk.surface = .live; desk.modal = .replay }
                }
                if !desk.example && !desk.replaying && !desk.ended {
                    Button("Add meeting sources…") { desk.surface = .live; desk.modal = .sources }.disabled(desk.indexing)
                }
                Divider()
                Button("Quit Counterexample") { NSApp.terminate(nil) }.keyboardShortcut("q",modifiers:.command)
            } label: { Image(systemName:"ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("Options")
        }.padding(.horizontal,16).padding(.vertical,10).tint(.secondary)
    }

    @ViewBuilder private var live: some View {
        if desk.idle {
            VStack(alignment:.leading,spacing:18) {
                HStack(spacing:8) {
                    Image(systemName:desk.paused ? "pause.circle" : "waveform").foregroundStyle(ink)
                    Text(desk.paused ? "Detection paused" : "Watching for calls")
                    Spacer()
                    Text("Audio off").foregroundStyle(.secondary)
                }.font(.callout.weight(.medium))
                VStack(alignment:.leading,spacing:7) {
                    Text(desk.paused ? "Start when you’re ready" : "Ready for your next meeting")
                        .font(.readingTitle)
                    Text(desk.paused ? "Resume detection to get a prompt when a call starts." : "When a call starts, choose whether to listen. You’ll see questions and supporting evidence here.")
                        .font(.readingBody).lineSpacing(3).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }
                HStack(spacing:12) {
                    if desk.paused {
                        Button("Resume detection") { desk.toggleDetection() }.buttonStyle(.borderedProminent)
                    }
                    Button("Start listening…") { desk.modal = .listen }.buttonStyle(.borderedProminent)
                    Button("Check calendar") { desk.checkCalendar() }.disabled(desk.checking)
                    if desk.checking { ProgressView().controlSize(.small) }
                }
                if !desk.paused {
                    Divider()
                    Upcoming(desk:desk)
                }
                if !desk.feedback.isEmpty { Text(desk.feedback).font(.callout).foregroundStyle(.secondary) }
                MemoryAccessRow(desk:desk)
                if let problem = audio.problem { Text(problem).foregroundStyle(.red) }
            }.padding(24).frame(maxWidth:.infinity,alignment:.leading)
            Divider()
            HStack {
                if let recent = desk.records.first {
                    Button { desk.openMemory(recent.id) } label: {
                        Label("Review last meeting",systemImage:"clock").lineLimit(1)
                    }
                } else {
                    Button("Try a practice call") { desk.reset(sample:true) }
                }
                Spacer()
                Button("Start a typed meeting") { desk.manual = true }
            }.buttonStyle(.borderless).font(.callout.weight(.medium)).padding(.horizontal,24).padding(.vertical,16)
        } else {
            // Only the reading area scrolls. Keep the panes and meeting controls within reach.
            let available = min(NSScreen.main?.visibleFrame.height ?? 800,800)
            let reserved: CGFloat = (desk.expanded ? 494 : 282) + (desk.callPrompt == nil ? 0 : 70) +
                (desk.meetingCues.isEmpty ? 0 : 41)
            if desk.manual && !desk.example && !desk.replaying && !desk.ended {
                VStack(spacing:0) {
                    MeetingBar(desk:desk,ink:ink)
                    TypedConversation(desk:desk,settings:desk.models,run:liveRun,ink:ink)
                }.frame(height:max(180,available - reserved))
            } else {
                ScrollView {
                    VStack(spacing:0) {
                        if !desk.example && !desk.replaying && !desk.ended {
                            MeetingBar(desk:desk,ink:ink)
                        }
                        Focus(desk:desk,audio:audio,run:desk.models.live,settings:desk.models,ink:ink)
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .onScrollGeometryChange(for:CGFloat.self) { ceil($0.contentSize.height) } action: { _,height in
                    if height > 0 { readingHeight = height }
                }
                .frame(height:min(readingHeight,max(120,available - reserved)))
            }
            Divider()
            detailBar
            Divider()
            if desk.expanded { Details(desk:desk,run:liveRun); Divider() }
            Controls(desk:desk,audio:audio,confirmReset:$confirmReset)
        }
    }

    private var detailBar: some View {
        HStack(spacing: 16) {
            Button {
                desk.show(.evidence)
            } label: {
                Label("Evidence \(liveRun.turnID == nil ? desk.meeting.cue?.hits.count ?? 0 : liveRun.evidence.count)", systemImage: "text.book.closed")
            }
            Button { desk.show(.transcript) } label: { Label("Transcript", systemImage: "text.alignleft") }
            if !desk.example && !desk.replaying && !desk.ended, let last = desk.meeting.turns.last {
                Button {
                    if desk.meeting.cueTurn?.id == last.id || desk.meeting.exchange != nil { desk.investigateCue() }
                    else { desk.receive(Selection(text:last.text,notice:nil)) }
                } label: { Label("Investigate in Check",systemImage:"magnifyingglass") }
            } else {
                Button { desk.show(.saved) } label: { Label("Saved \(desk.meeting.saved.count)", systemImage: "bookmark") }
            }
            Spacer()
            if desk.expanded {
                Button { desk.expanded = false } label: { Image(systemName: "chevron.up") }
                    .accessibilityLabel("Collapse")
            }
        }.font(.callout.weight(.medium)).buttonStyle(.borderless)
        .padding(.horizontal,24).padding(.vertical,12)
    }
}

private struct MeetingBar: View {
    @ObservedObject var desk: Desk
    let ink: Color
    var body: some View {
        VStack(alignment:.leading,spacing:7) {
            HStack(spacing:8) {
                Image(systemName:desk.paused ? "pause.circle" : desk.client == nil ? "waveform" : "phone.fill")
                    .foregroundStyle(ink)
                Text(desk.paused ? "Detection paused" : desk.client.map { "Call in " + $0 } ?? (desk.manual ? "Typed meeting" : "Manual meeting"))
                    .font(.callout.weight(.medium))
                Spacer()
                if desk.fetching || desk.checking { ProgressView().controlSize(.small) }
                Menu {
                    Button("Set a local project…") { desk.modal = .project }
                    ForEach(desk.customProjects,id:\.self) { name in Button(name) { desk.setLocalProject(name) } }
                    Button("Use conversation only") { desk.selectProject(nil) }
                    Divider()
                    ForEach(desk.projects,id:\.self) { name in
                        Button(name) { desk.selectProject(name) }
                    }
                    if desk.projects.isEmpty { Text("No projects found") }
                } label: {
                    Label(desk.project ?? desk.current.projectLabel ?? "Project",systemImage:"folder")
                        .lineLimit(1).truncationMode(.middle)
                }.fixedSize(horizontal:false,vertical:true).frame(maxWidth:185,alignment:.trailing)
                    .help("Choose a project or turn off automatic sources")
                    .accessibilityLabel("Project")
            }
            if let event = desk.appointment {
                Text(event.title).font(.headline).lineLimit(2)
            }
            if !desk.choices.isEmpty {
                Menu("Choose meeting") {
                    ForEach(Array(desk.choices.enumerated()),id:\.offset) { _,event in
                        Button(event.title + " · " + event.start.formatted(date:.omitted,time:.shortened)) {
                            if desk.choices.contains(event) { desk.selectEvent(event) }
                        }.disabled(desk.loadingAgenda)
                    }
                }.fixedSize()
            }
            if desk.checking || desk.fetching || !desk.contextNote.isEmpty {
                Text(desk.checking ? "Checking your calendar…" : desk.fetching ? "Finding related work…" :
                    desk.contextNote + " · " + String(desk.sourceNames.count) + (desk.sourceNames.count == 1 ? " source" : " sources"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if desk.retaining || desk.pendingCount > 0 { MemoryAccessRow(desk:desk) }
            if desk.meeting.turns.isEmpty {
                Toggle(desk.waitingForMemory ? "Save when Memory unlocks" : "Save in Memory on this Mac",isOn:$desk.retaining).font(.callout)
            } else if !desk.retaining || desk.currentSaved {
                Label(desk.retaining ? "Saving to Memory" : "Memory off for this meeting",
                      systemImage:desk.retaining ? "lock" : "eye.slash").font(.callout).foregroundStyle(.secondary)
            }
            if !desk.feedback.isEmpty { Text(desk.feedback).font(.caption).foregroundStyle(.secondary) }
        }.padding(.horizontal,24).padding(.top,16)
    }
}

private struct MeetingAction: View {
    @ObservedObject var desk: Desk
    let event: Appointment

    var body: some View {
        if let label = desk.joinLabel(event), let host = event.actionURL?.host {
            Button(label) { desk.join(event) }
                .buttonStyle(.borderless).font(.body.weight(.semibold)).fixedSize()
                .disabled(desk.loadingAgenda)
                .help("Open " + host)
                .accessibilityLabel(label + " " + event.title)
                .accessibilityHint("Opens " + host)
        }
    }
}

private struct Upcoming: View {
    @ObservedObject var desk: Desk

    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                Text(desk.meetingCues.isEmpty ? "Next 24 hours" : "Meetings").font(.headline)
                Spacer()
                if desk.loadingAgenda { ProgressView().controlSize(.small) }
                Button { desk.refreshAgenda() } label: { Image(systemName:"arrow.clockwise") }
                    .buttonStyle(.borderless).accessibilityLabel("Refresh meetings")
                    .disabled(desk.loadingAgenda || desk.paused)
            }
            if desk.paused || !desk.agendaStatus.isEmpty {
                Text(desk.paused ? "Resume detection to see your meetings." : desk.agendaStatus)
                    .font(.callout).foregroundStyle(.secondary)
            }
            if !desk.agenda.isEmpty {
                ScrollView {
                    VStack(spacing:6) {
                        ForEach(Array(desk.agenda.enumerated()),id:\.offset) { _,event in
                            let phase = desk.meetingCues.first(where:{ $0.event == event })?.phase
                            HStack {
                                VStack(alignment:.leading,spacing:2) {
                                    Text(event.title).lineLimit(1).help(event.title)
                                    Text((phase?.rawValue ?? (Calendar.current.isDateInToday(event.start) ? "Today" : "Tomorrow")) + " · " + event.start.formatted(date:.omitted,time:.shortened))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                MeetingAction(desk:desk,event:event)
                            }.frame(height:38)
                        }
                    }
                }.frame(height:CGFloat(min(3,desk.agenda.count) * 44 - 6))
            }
        }
    }
}

private struct Focus: View {
    @ObservedObject var desk: Desk
    @ObservedObject var audio: Listening
    @ObservedObject var run: ReviewRun
    @ObservedObject var settings: ReviewSettings
    let ink: Color

    var body: some View {
        let live = settings.liveEnabled && !desk.example && !desk.replaying && !desk.ended
        let points = live ? desk.suggestions : [], current = live ? desk.suggestion : nil
        VStack(alignment: .leading, spacing: 12) {
            if !desk.example && !desk.replaying && !desk.ended {
                MeetingAI(desk:desk,settings:settings,run:run)
            }
            if desk.ended {
                Text("Meeting ended").font(.readingTitle)
                if desk.retaining || desk.pendingCount > 0 { MemoryAccessRow(desk:desk) }
                if !desk.meeting.turns.isEmpty && !desk.waitingToSave {
                    Text(desk.currentSaved
                         ? "Saved in Memory on this Mac." : "This conversation will clear when you choose Done.")
                        .foregroundStyle(.secondary)
                }
            } else if let current {
                point(current)
            } else if run.quiet {
                HStack {
                    Text("Ready for the next turn").foregroundStyle(.secondary)
                    Spacer()
                    Button("New topic") { desk.meeting.dismiss(); desk.refresh() }.controlSize(.small)
                }
            } else if !run.answer.isEmpty {
                if let turn = run.turnID, let advice = run.advice(for:turn) {
                    LiveSupport(advice:advice,copy:desk.copy).id(turn)
                } else {
                    Text(verbatim:run.recommendation).font(.readingBody).lineSpacing(2)
                        .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                }
                Button("Dismiss") { desk.meeting.dismiss(); desk.refresh() }
            } else if settings.liveEnabled && (desk.meeting.cue != nil || desk.meeting.exchange?.reply != nil) {
                if let trigger = desk.meeting.cue?.trigger {
                    Text(verbatim:trigger).lineLimit(3).foregroundStyle(.secondary)
                }
                if !run.busy {
                    HStack {
                        Button("Review current claim") { desk.refresh(newTurn:true) }
                        Button("Dismiss") { desk.meeting.dismiss(); desk.refresh() }
                    }
                }
            } else if desk.replaying, let last = desk.meeting.turns.last {
                Text(verbatim:last.text).font(.readingBody).textSelection(.enabled)
                ModelReviewButton(settings:settings,preview:desk.livePreview,material:desk.liveMaterial)
                    .id(last.id)
            } else if desk.example, let cue = desk.meeting.cue, !cue.question.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Image(systemName: "waveform").foregroundStyle(ink)
                    Text((desk.meeting.cueTurn.map { $0.label(desk.meeting.names) + " · " } ?? "") + cue.trigger).lineLimit(2).fixedSize(horizontal: false, vertical: true).foregroundStyle(.secondary)
                        .help(cue.trigger).textSelection(.enabled)
                }.font(.callout)
                Text(desk.wording)
                    .font(.questionTitle)
                    .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                if let explanation = desk.meeting.exchange?.explanation ?? cue.rationale {
                    Text(explanation).font(.readingBody).lineSpacing(3).fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                }
                if let hit = cue.hits.first {
                    Button { desk.show(.evidence) } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 7) {
                            Image(systemName: "doc.text.magnifyingglass").foregroundStyle(ink)
                            Text(hit.text).lineLimit(3).fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.down").font(.caption)
                                .rotationEffect(.degrees(desk.expanded && desk.pane == .evidence ? 180 : 0))
                        }.font(.callout).padding(10)
                            .background(ink.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
                    }.buttonStyle(.plain).accessibilityLabel("Show evidence. " + hit.text)
                } else {
                    Label(desk.meeting.coach.items.isEmpty ? "Question based on the conversation" : "No matching source. Check with the speaker.", systemImage: "bubble.left")
                        .font(.caption).foregroundStyle(.secondary)
                }
                HStack(spacing:12) {
                    ModelReviewButton(settings:desk.models,preview:desk.livePreview,material:desk.liveMaterial)
                        .id(cue.id).id(desk.revision)

                }.font(.callout)
                HStack(spacing: 12) {
                    if desk.refining {
                        ProgressView().controlSize(.small)
                        Text("Thinking on device").font(.caption).foregroundStyle(.secondary)
                    } else if desk.alternative != nil {
                        Button { desk.showAlternative.toggle() } label: {
                            Label(desk.showAlternative ? "Quick question" : "AI wording", systemImage: desk.showAlternative ? "arrow.uturn.backward" : "sparkles")
                        }.buttonStyle(.borderless)
                    } else {
                        Text(cue.kind).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { desk.copy(desk.wording) } label: { Image(systemName: "doc.on.doc") }
                        .buttonStyle(.borderless).accessibilityLabel("Copy question").help("Copy question")
                    let saved = desk.meeting.saved.contains(desk.wording)
                    Button {
                        desk.bookmark(desk.wording)
                    } label: { Image(systemName: saved ? "bookmark.fill" : "bookmark") }
                        .buttonStyle(.borderless).accessibilityLabel(saved ? "Unsave question" : "Save question")
                        .help(saved ? "Remove from saved questions" : "Save for this meeting")

                    Button("Dismiss") { desk.meeting.dismiss(); desk.refresh() }.controlSize(.small)
                }
            } else if settings.liveEnabled, let exchange = desk.meeting.exchange, exchange.reply == nil {
                Text("Waiting for a reply")
                    .font(.headline).foregroundStyle(ink)
                Text(exchange.question).font(.callout).foregroundStyle(.secondary).lineLimit(3)
                Button("New topic") { desk.meeting.dismiss(); desk.refresh() }.controlSize(.small)
            } else {
                if audio.status == nil && desk.meeting.history.isEmpty {
                    Text(desk.manual ? "What came up?" : "Ready when you are").font(.readingTitle)
                    Text(desk.manual ? "Add a claim, estimate or reply below. Audio is off." : "Audio is off. Choose Listen to include both sides of the call.")
                        .font(.readingBody).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                } else {
                    Text(settings.liveEnabled ? "Ready for the next turn" : "AI review is off")
                        .font(.readingTitle)
                    Text(desk.meeting.turns.last.map { $0.label(desk.meeting.names) + " · " + $0.text } ?? "Speak or play meeting audio to begin.")
                        .foregroundStyle(.secondary).lineLimit(3).textSelection(.enabled)

                }
            }
            AdvisorStatus(run:run,settings:settings)
            EarlierSuggestions(desk:desk,points:points.filter { $0.id != current?.id })
            if !audio.partial.isEmpty {
                Text(audio.partial).lineLimit(2).foregroundStyle(.secondary).font(.caption)
            }
        }
        .padding(.horizontal,24).padding(.vertical,18)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func point(_ point: Desk.Suggestion) -> some View {
        let line = point.advice.line ?? "", ask = line.hasSuffix("?")
        VStack(alignment:.leading,spacing:6) {
            Label(point.advice.prepared ? "Say why" : ask ? "Ask this" : "Say this",systemImage:"bubble.left")
                .font(.callout.weight(.semibold)).foregroundStyle(ink)
            Text(verbatim:line).font(.questionTitle).lineSpacing(2)
                .fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
            if point.id != desk.meeting.turns.last?.id {
                Text(verbatim:"After " + point.turn.label(desk.meeting.names) + ": " + point.claim)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).help(point.claim)
            }
        }
        HStack {
            Button(ask ? "Asked" : "Said") { desk.asked(point) }
                .help("Keep this point open for the reply")
            Button("Copy") { desk.copy(line) }.buttonStyle(.borderless)
            Spacer()
            Button("Dismiss") { desk.dismiss(point) }
        }
        LiveSupport(advice:point.advice,copy:desk.copy).id(point.id)
    }
}

// The user can catch up on what was offered without the current point losing its place.
private struct EarlierSuggestions: View {
    let desk: Desk
    let points: [Desk.Suggestion]
    @State private var showingAll = false

    var body: some View {
        if !points.isEmpty {
            VStack(alignment:.leading,spacing:8) {
                Divider().padding(.vertical,4)
                HStack {
                    Text("Earlier suggestions").font(.callout.weight(.semibold))
                    Spacer()
                    if points.count > 3 {
                        Button(showingAll ? "Show fewer" : "Show all \(points.count)") { showingAll.toggle() }
                            .buttonStyle(.borderless).controlSize(.small)
                    }
                }
                ForEach(showingAll ? points : Array(points.prefix(3))) { point in
                    let line = point.advice.line ?? "", used = line.hasSuffix("?") ? "Asked" : "Said"
                    HStack(alignment:.firstTextBaseline,spacing:10) {
                        VStack(alignment:.leading,spacing:2) {
                            Text(verbatim:line).font(.readingBody).fixedSize(horizontal:false,vertical:true)
                            Text(verbatim:"After " + point.turn.label(desk.meeting.names) + ": " + point.claim)
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1).help(point.claim)
                        }.textSelection(.enabled)
                        Spacer(minLength:4)
                        if point.advice.raised {
                            Label(used,systemImage:"checkmark").font(.caption).foregroundStyle(.secondary)
                        } else {
                            Button(used) { desk.asked(point) }.controlSize(.small)
                                .accessibilityLabel(used + ": " + line).help("Keep this point open for the reply")
                        }
                        Button { desk.copy(line) } label: { Image(systemName:"doc.on.doc") }
                            .buttonStyle(.borderless).help("Copy").accessibilityLabel("Copy: " + line)
                    }
                }
            }
        }
    }
}

private struct Controls: View {
    @ObservedObject var desk: Desk
    @ObservedObject var audio: Listening
    @Binding var confirmReset: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let error = audio.problem {
                HStack {
                    Image(systemName: "exclamationmark.triangle")
                    Text(error).font(.callout).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button { audio.problem = nil } label: { Image(systemName: "xmark") }.accessibilityLabel("Dismiss error")
                }
            }
            if desk.ended {
                HStack {
                    if desk.records.contains(where:{ $0.id == desk.current.id }) {
                        Button("Review in Memory") { desk.openMemory(desk.current.id) }
                    }
                    Spacer()
                    Button("Done") { desk.reset() }.buttonStyle(.borderedProminent)
                }
            } else if desk.example || desk.meeting.replayPosition > 0 {
                HStack {
                    Text(desk.example ? "Practice call" : "Transcript replay").font(.callout.weight(.medium))
                    let position = desk.meeting.replayPosition
                    Text("\(position) / \(position + desk.meeting.pending.count)").monospacedDigit().foregroundStyle(.secondary)
                    Spacer()
                    Button(desk.example ? "Exit practice" : "End replay") { desk.reset() }
                    if !desk.meeting.pending.isEmpty {
                        Button("Next turn") { desk.advance() }.buttonStyle(.borderedProminent)
                            .keyboardShortcut(.rightArrow,modifiers:.command)
                    } else if desk.example { Button("Replay") { desk.reset(sample:true) } }
                }
            } else {
                HStack(spacing:10) {
                    if let status = audio.status {
                        Button { audio.stop() } label: { Label("Stop",systemImage:"stop.fill") }
                            .buttonStyle(.borderedProminent).tint(.red)
                        Text(status).font(.caption).foregroundStyle(.secondary)
                    } else {
                        Button("Listen…") { desk.modal = .listen }.buttonStyle(.borderedProminent)
                    }
                    Picker("Mode",selection:$desk.meeting.mode) {
                        ForEach(Mode.allCases,id:\.self) { mode in Text(mode.rawValue) }
                    }.labelsHidden().fixedSize()
                    .onChange(of:desk.meeting.mode) {
                        if desk.meeting.cue != nil { desk.meeting.reconsider(); desk.refresh() }
                    }
                    Spacer()
                    if !desk.manual {
                        Button("Type") { desk.manual = true }.buttonStyle(.borderless)
                    }
                    Button("End meeting") {
                        if audio.status == nil && desk.meeting.turns.isEmpty && desk.draft.isEmpty { desk.reset() }
                        else { confirmReset = true }
                    }.keyboardShortcut("n",modifiers:.command)
                }
                if desk.manual {
                    HStack(spacing:10) {
                        TextField(desk.meeting.exchange.map { $0.reply == nil ? "What did they say back?" : "Add another detail or a new topic" } ?? "What did someone say?",text:$desk.draft)
                            .font(.readingBody).textFieldStyle(.plain).onSubmit { desk.submit() }
                        Button("Add") { desk.submit() }.buttonStyle(.borderedProminent)
                            .disabled(desk.draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                    }.padding(.leading,14).padding(.trailing,7).padding(.vertical,7)
                        .background(.primary.opacity(0.05),in:Capsule())
                        .overlay(Capsule().stroke(.quaternary))
                }
            }
        }.padding(.horizontal,24).padding(.vertical,14)
    }
}
