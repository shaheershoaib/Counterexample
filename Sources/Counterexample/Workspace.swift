import AppKit
import SwiftUI
import Engine
import ServiceManagement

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

struct Workspace: View {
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
    }

    var body: some View {
        VStack(spacing:0) {
            header
            Divider()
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
        .frame(width:desk.surface == .memory ? 790 : desk.surface == .check ? 494 : 464)
        .background(FloatWindow(pin:desk.pinned))
        .tint(ink)
        .sheet(isPresented:$desk.showingSettings) { AdvisorSettings(desk:desk,settings:desk.models) }
        .sheet(item:$desk.modal) { kind in EntrySheet(desk:desk,kind:kind) }
        .confirmationDialog("Switch to the detected call?",isPresented:$confirmSwitch,titleVisibility:.visible) {
            Button("End current session and switch",role:.destructive) { desk.openDetectedCall() }
            Button("Keep current session",role:.cancel) { desk.dismissPrompt() }
        } message: {
            Text("Saved meetings stay in Memory. Unsaved text and drafts will be cleared. You can choose whether to listen next.")
        }
        .confirmationDialog("End this meeting?",isPresented:$confirmReset,titleVisibility:.visible) {
            Button("End meeting",role:.destructive) { desk.reset() }
            Button("Cancel",role:.cancel) {}
        } message: {
            Text(desk.retaining && desk.historyError.isEmpty ? "Listening will stop. Saved meetings stay in Memory until you delete them." : "Listening will stop. Unsaved text and questions will be cleared.")
        }
        .animation(reduceMotion ? nil : .easeOut(duration:0.18),value:desk.expanded)
        .fixedSize(horizontal:false,vertical:true)
    }

    private var header: some View {
        HStack(spacing:12) {
            ForEach(Desk.Surface.allCases,id:\.self) { tab in
                Button { desk.surface = tab } label: {
                    Label(tab.rawValue,systemImage:tab.icon)
                        .font(.system(size:13,weight:desk.surface == tab ? .semibold : .regular))
                        .foregroundStyle(desk.surface == tab ? ink : Color.secondary)
                        .padding(.horizontal,6).frame(height:46).contentShape(Rectangle())
                        .overlay(alignment:.bottom) {
                            if desk.surface == tab { Rectangle().fill(ink).frame(height:2) }
                        }
                }.buttonStyle(.plain).accessibilityAddTraits(desk.surface == tab ? .isSelected : [])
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
                Toggle("Open at login",isOn:Binding(get:{ SMAppService.mainApp.status == .enabled },set:{ _ in desk.toggleLogin() }))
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
        }.padding(.horizontal,16)
    }

    @ViewBuilder private var live: some View {
        if desk.idle {
            VStack(alignment:.leading,spacing:14) {
                HStack(spacing:8) {
                    Image(systemName:desk.paused ? "pause.circle" : "waveform").foregroundStyle(ink)
                    Text(desk.paused ? "Detection paused" : "Watching for calls")
                    Spacer()
                    Text("Audio off").foregroundStyle(.secondary)
                }.font(.callout.weight(.medium))
                VStack(alignment:.leading,spacing:7) {
                    Text(desk.paused ? "Start when you’re ready" : "Ready for your next meeting")
                        .font(.system(size:24,weight:.medium,design:.serif))
                    Text(desk.paused ? "Resume detection to get a prompt when a call starts." : "When a call starts, you’ll get a prompt to listen. Questions and evidence will appear here.")
                        .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }.padding(.vertical,4)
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
                if !desk.historyError.isEmpty { Text(desk.historyError).foregroundStyle(.red) }
                if let problem = audio.problem { Text(problem).foregroundStyle(.red) }
            }.padding(20).frame(maxWidth:.infinity,alignment:.leading).background(Color(nsColor:.textBackgroundColor))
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
            }.buttonStyle(.borderless).font(.callout).padding(.horizontal,20).padding(.vertical,14)
        } else {
            if !desk.example && !desk.replaying {
                MeetingBar(desk:desk,ink:ink)
                Divider()
            }
            Focus(desk:desk,audio:audio,run:desk.models.live,settings:desk.models,ink:ink)
            Divider()
            if desk.expanded { Details(desk:desk); Divider() }
            Controls(desk:desk,audio:audio,confirmReset:$confirmReset)
        }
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
                Text(desk.ended ? "Call ended" : desk.replaying ? "Transcript replay" :
                        desk.paused ? "Detection paused" : desk.client.map { "Call in " + $0 } ?? (desk.manual ? "Typed meeting" : "Manual meeting"))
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
                    .disabled(desk.ended || desk.replaying)
                    .help("Choose a project or turn off automatic sources")
                    .accessibilityLabel("Project")
            }
            if let event = desk.appointment {
                Text(event.title).font(.headline).lineLimit(2)
            }
            if !desk.choices.isEmpty {
                Menu("Choose meeting") {
                    ForEach(desk.choices.indices,id:\.self) { i in
                        let event = desk.choices[i]
                        Button(event.title + " · " + event.start.formatted(date:.omitted,time:.shortened)) { desk.selectEvent(event) }
                    }
                }.fixedSize()
            }
            if desk.checking || desk.fetching || !desk.contextNote.isEmpty {
                Text(desk.checking ? "Checking your calendar…" : desk.fetching ? "Finding related work…" :
                    desk.contextNote + " · " + String(desk.sourceNames.count) + (desk.sourceNames.count == 1 ? " source" : " sources"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !desk.historyError.isEmpty { Text(desk.historyError).font(.callout).foregroundStyle(.red) }
            if !desk.ended && desk.meeting.replayPosition == 0 {
                if desk.meeting.turns.isEmpty {
                    Toggle("Save in Memory on this Mac",isOn:$desk.retaining).font(.caption)
                } else if !desk.retaining || desk.historyError.isEmpty {
                    Label(desk.retaining ? "Saving to Memory" : "Memory off for this meeting",
                          systemImage:desk.retaining ? "lock" : "eye.slash").font(.caption).foregroundStyle(.secondary)
                }
            }
            if !desk.feedback.isEmpty { Text(desk.feedback).font(.caption).foregroundStyle(.secondary) }
        }.padding(.horizontal,18).padding(.vertical,10)
    }
}

private struct Upcoming: View {
    @ObservedObject var desk: Desk

    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                Text("Next 24 hours").font(.headline)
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
                        ForEach(desk.agenda.indices,id:\.self) { index in
                            let event = desk.agenda[index]
                            HStack {
                                VStack(alignment:.leading,spacing:2) {
                                    Text(event.title).lineLimit(1).help(event.title)
                                    Text((event.start <= Date() ? "Now" : Calendar.current.isDateInToday(event.start) ? "Today" : "Tomorrow") + " · " + event.start.formatted(date:.omitted,time:.shortened))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if let host = event.joinURL?.host {
                                    Button("Join") { desk.join(event) }.help("Open " + host)
                                        .accessibilityHint("Opens " + host)
                                }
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
        VStack(alignment: .leading, spacing: 12) {
            if !desk.example && !desk.replaying && !desk.ended && settings.canAdvise {
                Toggle("Use " + settings.provider.rawValue + " for this meeting",isOn:$settings.liveEnabled)
                    .toggleStyle(.switch).controlSize(.small)
                if !settings.liveEnabled {
                    Text("Off. Enabling shares new claims, replies, recent context and matching evidence.").font(.caption).foregroundStyle(.secondary)
                }
            }
            AdvisorStatus(run:run,settings:settings)
            if !run.answer.isEmpty {
                Text(verbatim:run.recommendation).fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                if let question = run.question {
                    Text(verbatim:question).font(.system(size:22,weight:.medium,design:.serif))
                        .fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                }
                HStack {
                    if let question = run.question {
                        Button("Copy question") { desk.copy(question) }.buttonStyle(.borderless)
                        if desk.meeting.cue != nil { Button("Asked") { desk.asked() } }
                    }
                    Spacer()
                    Button("Dismiss") { desk.meeting.dismiss(); desk.refresh() }
                }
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
            } else if let cue = desk.meeting.cue, !cue.question.isEmpty {
                if !desk.example && !desk.replaying { Text("Local suggestion").font(.caption).foregroundStyle(.secondary) }
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Image(systemName: "waveform").foregroundStyle(ink)
                    Text((desk.meeting.cueTurn.map { $0.label(desk.meeting.names) + " · " } ?? "") + cue.trigger).lineLimit(2).fixedSize(horizontal: false, vertical: true).foregroundStyle(.secondary)
                        .help(cue.trigger).textSelection(.enabled)
                }.font(.callout)
                if let explanation = desk.meeting.exchange?.explanation ?? cue.rationale {
                    Text(explanation).font(.callout).fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                }
                Text(desk.wording)
                    .font(.system(size: 22, weight: .medium, design: .serif))
                    .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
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
                    if !desk.example && !desk.replaying {
                        Button("Investigate in Check") { desk.investigateCue() }.buttonStyle(.borderless)
                    }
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
                    if !desk.replaying && !desk.example {
                        Button("Asked") { desk.asked() }.controlSize(.small).help("Keep this question open for the reply")
                    }
                    Button("Dismiss") { desk.meeting.dismiss(); desk.refresh() }.controlSize(.small)
                }
            } else if let exchange = desk.meeting.exchange {
                Text(exchange.reply == nil ? "Waiting for the answer" : exchange.resolved ? "Concern addressed" : "Reply considered")
                    .font(.headline).foregroundStyle(ink)
                Text(exchange.question).font(.callout).foregroundStyle(.secondary).lineLimit(3)
                if let reply = exchange.reply {
                    Text(reply).lineLimit(2).textSelection(.enabled)
                    Text(exchange.explanation).fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                } else {
                    Text(desk.manual ? "Add their reply below. I'll check it against the original claim." : "I'll check the response against the original claim.")
                        .fixedSize(horizontal:false,vertical:true)
                }
                HStack {
                    if desk.refining { ProgressView().controlSize(.small) }
                    ModelReviewButton(settings:desk.models,preview:desk.livePreview,material:desk.liveMaterial)
                        .id(exchange.id).id(desk.revision)
                    Spacer()
                    Button("New topic") { desk.meeting.dismiss(); desk.refresh() }.controlSize(.small)
                }
            } else {
                if audio.status == nil && desk.meeting.history.isEmpty {
                    Text(desk.ended ? "Meeting ended" : desk.client != nil ? "Call detected" : desk.manual ? "Typed meeting" : "Ready when you are")
                        .font(.system(size:23,weight:.medium,design:.serif))
                    if !desk.ended {
                        Text(desk.manual ? "Add what someone said below. Audio is off." : "Audio is off. Choose Listen to include both sides of the call.")
                            .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    }
                } else {
                    Text(audio.status == nil ? "No open question" : "Listening for a question")
                        .font(.system(size: 21, weight: .medium, design: .serif))
                    Text(desk.meeting.turns.last.map { $0.label(desk.meeting.names) + " · " + $0.text } ?? "Speak or play meeting audio to begin.")
                        .foregroundStyle(.secondary).lineLimit(3).textSelection(.enabled)
                    if !desk.meeting.history.isEmpty {
                        Button(settings.liveEnabled ? "Review last turn" : "Suggest a question") { desk.meeting.reconsider(); desk.refresh(newTurn:settings.liveEnabled) }
                    }
                }
            }
            if !audio.partial.isEmpty {
                Text(audio.partial).lineLimit(2).foregroundStyle(.secondary).font(.caption)
            }
            HStack(spacing: 16) {
                Button {
                    desk.show(.evidence)
                } label: {
                    Label("Evidence \(desk.meeting.cue?.hits.count ?? 0)", systemImage: "text.book.closed")
                }
                Button { desk.show(.transcript) } label: { Label("Transcript", systemImage: "text.alignleft") }
                Button { desk.show(.saved) } label: { Label("Saved \(desk.meeting.saved.count)", systemImage: "bookmark") }
                Spacer()
                if desk.expanded {
                    Button { desk.expanded = false } label: { Image(systemName: "chevron.up") }
                        .accessibilityLabel("Collapse")
                }
            }.font(.callout).buttonStyle(.borderless)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .textBackgroundColor))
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
                    HStack {
                        TextField(desk.meeting.exchange.map { $0.reply == nil ? "What was their answer?" : "Add another detail or a new topic" } ?? "What did someone say?",text:$desk.draft)
                            .textFieldStyle(.roundedBorder).onSubmit { desk.submit() }
                        Button("Add") { desk.submit() }.disabled(desk.draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                    }
                }
            }
        }.padding(.horizontal,18).padding(.vertical,13)
    }
}
