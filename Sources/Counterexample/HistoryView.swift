import SwiftUI
import Engine

struct HistoryView: View {
    @ObservedObject var desk: Desk
    @State private var query = ""
    @State private var selected: UUID?
    @State private var deleting: Conversation?
    @State private var project = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let matches = desk.records.filter { $0.matches(query) }
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text("Meeting history").font(.title2.weight(.medium))
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if !desk.historyError.isEmpty { Text(desk.historyError).foregroundStyle(.red) }
            TextField("Search meetings, speakers, transcripts and questions",text:$query).textFieldStyle(.roundedBorder)
            if matches.isEmpty {
                ContentUnavailableView(query.isEmpty ? "No meetings yet" : "No matches",systemImage:"clock",
                    description:Text(query.isEmpty ? "Enable saving before a meeting to keep an encrypted transcript and questions on this Mac." : "Try another word or a project name."))
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                HStack(alignment:.top,spacing:16) {
                    List(matches,selection:$selected) { record in
                        VStack(alignment:.leading,spacing:4) {
                            Text(record.title).font(.headline).lineLimit(2)
                            Text(record.started.formatted(date:.abbreviated,time:.shortened)).font(.caption)
                            Text(record.projectLabel ?? "No linked project").font(.caption).foregroundStyle(.secondary)
                        }.padding(.vertical,5).tag(record.id)
                    }.listStyle(.inset).frame(width:215)
                    if let record = matches.first(where:{ $0.id == selected }) ?? matches.first {
                        detail(record).id(record.id)
                    }
                }
            }
        }.padding(20).frame(width:750,height:540)
        .alert("Delete this meeting?",isPresented:Binding(get:{ deleting != nil },set:{ if !$0 { deleting = nil } }),presenting:deleting) { record in
            Button("Cancel",role:.cancel) {}
            Button("Delete",role:.destructive) { desk.deleteMeeting(record.id) }
        } message: { _ in Text("Permanently remove this transcript and its questions from History. If the meeting is active, saving stops and the live transcript stays until you end it.") }
    }

    private func detail(_ record: Conversation) -> some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Text(record.title).font(.title3.weight(.semibold)).lineLimit(2)
                Spacer()
                Button("Delete…",role:.destructive) { deleting = record }
            }
            Menu {
                Button("Unlink project") { desk.move(record.id,to:nil) }
                ForEach(desk.availableScopes,id:\.self) { scope in
                    Button(scope.replacingOccurrences(of:"custom:",with:"Local · ").replacingOccurrences(of:"github:",with:"GitHub · ").replacingOccurrences(of:"local:",with:"Folder · ")) { desk.move(record.id,to:scope) }
                }
            } label: { Label(record.projectLabel ?? "Link a project",systemImage:"folder") }
            HStack {
                TextField("New local project",text:$project)
                Button("Link") { desk.move(record.id,to:Desk.localScope(project)); project = "" }
                    .disabled(project.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }
            Divider()
            let turns = record.turns.filter { $0.text.localizedCaseInsensitiveContains(query) || $0.label(record.names).localizedCaseInsensitiveContains(query) }
            let questions = record.questions.filter { $0.localizedCaseInsensitiveContains(query) }
            let filter = !query.isEmpty && (!turns.isEmpty || !questions.isEmpty)
            ScrollView {
                LazyVStack(alignment:.leading,spacing:12) {
                    if filter ? !questions.isEmpty : !record.questions.isEmpty {
                        Text("Questions").font(.headline)
                        ForEach(filter ? questions : record.questions,id:\.self) { question in
                            Label(question,systemImage:record.saved.contains(question) ? "bookmark.fill" : "questionmark.circle")
                                .textSelection(.enabled)
                        }
                    }
                    if !filter || !turns.isEmpty {
                        Text(filter ? "Matching lines" : "Transcript").font(.headline)
                        ForEach(filter ? turns : record.turns) { turn in
                            TranscriptLine(desk:desk,record:record,turn:turn)
                        }
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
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
            Text(turn.text).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
        }
    }
}
