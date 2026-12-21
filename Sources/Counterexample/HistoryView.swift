import SwiftUI
import Engine

struct MemoryAccessRow: View {
    @ObservedObject var desk: Desk

    var body: some View {
        if desk.waitingForMemory {
            HStack(spacing:10) {
                if desk.memoryState == .opening {
                    ProgressView().controlSize(.small)
                    Text("Opening Memory…")
                } else {
                    Image(systemName:"lock")
                    Text(desk.historyError.isEmpty ? "Memory is locked." : desk.historyError)
                }
                if desk.pendingCount > 0 {
                    Text("\(desk.pendingCount) unsaved. Unlock before quitting.").foregroundStyle(.secondary)
                }
                Spacer(minLength:0)
                if desk.memoryState == .locked {
                    Button("Unlock Memory") { desk.unlockMemory() }
                        .buttonStyle(.borderless).font(.callout.weight(.semibold))
                        .fixedSize().help("Allow Keychain access to open and save meetings on this Mac")
                }
            }.font(.callout).fixedSize(horizontal:false,vertical:true)
        } else if desk.pendingCount > 0 {
            HStack {
                Text("\(desk.pendingCount) unsaved. Check disk space and retry before quitting.")
                Spacer(minLength:0)
                Button("Retry save") { desk.retryPendingSaves() }
                    .buttonStyle(.borderless).fontWeight(.semibold).fixedSize()
            }.font(.callout)
        } else if !desk.historyError.isEmpty {
            Text(desk.historyError).font(.callout).foregroundStyle(.red)
        }
    }
}

struct HistoryView: View {
    @ObservedObject var desk: Desk
    @State private var query = ""
    @State private var deleting: Conversation?

    var body: some View {
        let matches = desk.records.filter { $0.contains(query,in:desk.records) }
        let selected = matches.first(where:{ $0.id == desk.memoryID }) ?? matches.first
        VStack(alignment:.leading,spacing:0) {
            if desk.waitingForMemory || desk.pendingCount > 0 || !desk.historyError.isEmpty { MemoryAccessRow(desk:desk).padding() }
            HStack(alignment:.top,spacing:0) {
                VStack(alignment:.leading,spacing:14) {
                    Text("Meetings").font(.readingTitle)
                    TextField("Search all meetings",text:$query)
                        .textFieldStyle(.roundedBorder).accessibilityLabel("Search meetings, speakers, evidence and questions")
                    ScrollView {
                        LazyVStack(spacing:3) {
                            ForEach(matches) { record in
                                Button { desk.memoryID = record.id } label: {
                                    VStack(alignment:.leading,spacing:5) {
                                        Text(record.started.formatted(date:.abbreviated,time:.shortened)).font(.caption).foregroundStyle(.secondary)
                                        Text(record.displayName).font(.readingBody.weight(.medium)).lineLimit(2).multilineTextAlignment(.leading)
                                        if let label = record.projectLabel {
                                            Label(label,systemImage:"folder").font(.caption).lineLimit(1)
                                        }
                                    }.frame(maxWidth:.infinity,alignment:.leading).padding(10)
                                    .background(selected?.id == record.id ? Color.primary.opacity(0.08) : Color.clear,in:RoundedRectangle(cornerRadius:8))
                                    .contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                    Label("Encrypted on this Mac",systemImage:"lock").font(.caption).foregroundStyle(.secondary)
                }.padding(20).frame(width:252)
                Divider()
                Group {
                    if let record = selected {
                        ReviewDetail(desk:desk,record:record,query:query) { deleting = record }.id(record.id)
                    } else if desk.waitingForMemory {
                        ContentUnavailableView("Private on this Mac",systemImage:"lock",
                            description:Text("Unlock Memory with Keychain to read saved meetings. Meetings waiting to save are cleared if you quit first."))
                    } else {
                        ContentUnavailableView(query.isEmpty ? "No meetings saved" : "No matching meetings",
                            systemImage:query.isEmpty ? "books.vertical" : "magnifyingglass",
                            description:Text(query.isEmpty ? "Keep Memory on when you start a meeting to review challenges, questions and evidence here." : "Search for a speaker, a project or a phrase from the conversation."))
                    }
                }.frame(maxWidth:.infinity,maxHeight:.infinity).background(Color(nsColor:.textBackgroundColor))
            }
        }.frame(height:548)
        .alert("Delete this meeting?",isPresented:Binding(get:{ deleting != nil },set:{ if !$0 { deleting = nil } }),presenting:deleting) { record in
            Button("Cancel",role:.cancel) {}
            Button("Delete",role:.destructive) { desk.deleteMeeting(record.id) }
        } message: { _ in Text("Remove the transcript, challenges and questions permanently. If the meeting is active, saving stops. Live text stays until you end it.") }
    }
}

private struct ReviewDetail: View {
    @ObservedObject var desk: Desk
    let record: Conversation
    let query: String
    let delete: () -> Void
    @State private var project = ""
    @State private var linking = false
    @State private var transcript = false
    @State private var focus: UUID?
    @State private var filter = ""

    var body: some View {
        let review = Review(record)
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text(record.started.formatted(date:.long,time:.shortened)).font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button { linking = true } label: {
                    Label(record.projectLabel ?? "Link project",systemImage:"folder")
                        .lineLimit(1).truncationMode(.middle)
                }.buttonStyle(.borderless).popover(isPresented:$linking) { projectPicker }
                Button("Delete…",role:.destructive,action:delete).controlSize(.small)
            }
            Text(review.title).font(.readingTitle).lineLimit(2)
            Picker("View",selection:$transcript) {
                Text("Review").tag(false)
                Text("Transcript (\(record.turns.count))").tag(true)
            }.labelsHidden().pickerStyle(.segmented).fixedSize()
            Divider()
            if transcript {
                TextField("Find in transcript",text:$filter).textFieldStyle(.roundedBorder)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:16) {
                        if transcript {
                            let turns = record.turns.filter { filter.isEmpty || $0.text.localizedCaseInsensitiveContains(filter) || $0.label(record.names).localizedCaseInsensitiveContains(filter) }
                            if turns.isEmpty { Text("No matching lines.").foregroundStyle(.secondary) }
                            ForEach(turns) { turn in
                                TranscriptLine(desk:desk,record:record,turn:turn)
                                    .frame(maxWidth:.infinity,alignment:.leading).padding(6)
                                    .background(turn.id == focus ? Color.accentColor.opacity(0.12) : .clear,in:RoundedRectangle(cornerRadius:6))
                                    .id(turn.id)
                            }
                        } else {
                            contents(review)
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(.bottom,12)
                }.id(transcript)
                .onChange(of:transcript) {
                    if transcript, let focus { DispatchQueue.main.async { proxy.scrollTo(focus,anchor:.center) } }
                    else { focus = nil }
                }
            }
        }.padding(24)
    }

    private var projectPicker: some View {
        VStack(alignment:.leading,spacing:12) {
            Text("Project").font(.headline)
            Menu("Choose project") {
                ForEach(desk.availableScopes,id:\.self) { scope in
                    Button(scope.replacingOccurrences(of:"custom:",with:"Local · ").replacingOccurrences(of:"github:",with:"GitHub · ").replacingOccurrences(of:"local:",with:"Folder · ")) {
                        desk.move(record.id,to:scope); linking = false
                    }
                }
            }.disabled(desk.availableScopes.isEmpty)
            TextField("New local project",text:$project)
            HStack {
                Button("Unlink") { desk.move(record.id,to:nil); linking = false }
                Spacer()
                Button("Link") { desk.move(record.id,to:Desk.localScope(project)); linking = false }
                    .disabled(project.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }
        }.padding().frame(width:260)
    }

    private func original(_ turn: Turn) -> some View {
        Button {
            filter = ""
            focus = turn.id
            transcript = true
        } label: {
            VStack(alignment:.leading,spacing:3) {
                Label(turn.label(record.names),systemImage:"text.quote").font(.caption.weight(.semibold)).foregroundStyle(.tint)
                Text(turn.text).font(.readingBody).lineSpacing(3).multilineTextAlignment(.leading).lineLimit(4)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).help("Show this line in the transcript")
    }

    @ViewBuilder private func section(_ title: String, _ turns: [Turn]) -> some View {
        if !turns.isEmpty {
            Text(title).font(.headline)
            ForEach(turns) { turn in original(turn) }
        }
    }

    @ViewBuilder private func contents(_ review: Review) -> some View {
        let events = record.challenges ?? []
        if !query.isEmpty {
            section("Matching lines",record.turns.filter { $0.text.localizedCaseInsensitiveContains(query) || $0.label(record.names).localizedCaseInsensitiveContains(query) })
        }
        if !events.isEmpty {
            Text("Challenges").font(.headline)
            ForEach(events) { event in
                if let turn = record.turns.first(where:{ $0.id == event.id }) {
                    VStack(alignment:.leading,spacing:9) {
                        Text(event.kind).font(.callout.weight(.semibold)).foregroundStyle(.secondary)
                        original(turn)
                        Text("Assumption to test").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Text(event.assumption)
                        Label(record.saved.contains(event.question) ? "Bookmarked suggestion" : "Suggested question",systemImage:record.saved.contains(event.question) ? "bookmark.fill" : "bubble.left")
                            .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Text(event.question).font(.system(size:20,weight:.medium,design:.serif)).lineSpacing(2).textSelection(.enabled)
                        let hits = event.citations.compactMap { $0.resolve(in:desk.records,scope:record.project) }
                        ForEach(hits) { hit in EvidenceLine(hit:hit) }
                        if !event.citations.isEmpty && hits.isEmpty {
                            Text("Evidence no longer available for this project.").font(.caption).foregroundStyle(.secondary)
                        }
                        Divider().padding(.top,4)
                    }
                }
            }
        }
        section("Questions heard in the meeting",review.heard)
        section("Decisions and commitments",review.decisions)
        section("Follow-ups mentioned",review.followUps)
        if events.isEmpty && review.heard.isEmpty && review.decisions.isEmpty && review.followUps.isEmpty {
            section("From the conversation",Array(record.turns.prefix(2)))
        }
        if !review.otherSuggestions.isEmpty {
            Text(events.isEmpty ? "Suggested questions" : "Other suggestions").font(.headline)
            ForEach(review.otherSuggestions,id:\.self) { question in
                Label(question,systemImage:record.saved.contains(question) ? "bookmark.fill" : "bubble.left").textSelection(.enabled)
            }
        }
        Text("Questions heard are taken from spoken lines containing a question mark. Suggestions may never have been asked.")
            .font(.caption).foregroundStyle(.secondary)
    }
}

struct EvidenceLine: View {
    let hit: Passage
    var body: some View {
        VStack(alignment:.leading,spacing:4) {
            Label("\(hit.source) · Line \(hit.line)",systemImage:"doc.text.magnifyingglass")
                .font(.callout.weight(.semibold)).foregroundStyle(.secondary)
            Text(hit.text).font(.readingBody).lineSpacing(3).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
        }.padding(.vertical,4)
    }
}

struct TranscriptLine: View {
    @ObservedObject var desk: Desk
    let record: Conversation
    let turn: Turn
    @State private var editing = false
    @State private var name = ""
    var body: some View {
        VStack(alignment:.leading,spacing:3) {
            if turn.speaker == .others || turn.speaker == .room {
                Button {
                    name = turn.voice.flatMap { record.names[$0] } ?? turn.introducedName ?? ""
                    editing = true
                } label: {
                    Label(turn.label(record.names) + (turn.voice.flatMap { record.names[$0] } == nil ? turn.introducedName.map { " · " + $0 + "?" } ?? "" : ""),systemImage:"person.crop.circle")
                }.buttonStyle(.borderless).help("Name or correct this speaker")
                .popover(isPresented:$editing) {
                    VStack(alignment:.leading,spacing:12) {
                        Text("Who said this?").font(.headline)
                        Text("Speaker labels are estimates. Corrections apply only to this meeting.").font(.callout).foregroundStyle(.secondary)
                        let active = desk.current.id == record.id
                        let voices = active ? Set(record.voices + desk.meeting.turns.compactMap(\.voice)).sorted() : record.voices
                        let next = active ? desk.nextVoice : (voices.max() ?? 0) + 1
                        TextField("Speaker name",text:$name).textFieldStyle(.roundedBorder)
                        Button(turn.voice == nil ? "Name this speaker" : "Rename throughout meeting") {
                            let voice = turn.voice ?? next
                            if turn.voice == nil { desk.assign(record.id,turn:turn.id,voice:voice) }
                            desk.rename(record.id,voice:voice,name:name)
                            editing = false
                        }.keyboardShortcut(.defaultAction).disabled(name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                        if let voice = turn.voice, record.names[voice] != nil {
                            Button("Clear name") { desk.rename(record.id,voice:voice,name:""); editing = false }
                        }
                        Divider()
                        Menu("Change just this line") {
                            ForEach(voices,id:\.self) { voice in
                                Button(record.names[voice] ?? "Speaker \(voice)") {
                                    desk.assign(record.id,turn:turn.id,voice:voice); editing = false
                                }
                            }
                            Button("New speaker") { desk.assign(record.id,turn:turn.id,voice:next); editing = false }
                            Button("Unknown") { desk.assign(record.id,turn:turn.id,voice:nil); editing = false }
                        }
                    }.padding(16).frame(width:270)
                }
            } else {
                Text(turn.label(record.names)).font(.callout.weight(.semibold)).foregroundStyle(.secondary)
            }
            Text(turn.text).font(.readingBody).lineSpacing(3).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
        }
    }
}
