import SwiftUI
import Engine

struct Details: View {
    @ObservedObject var desk: Desk
    @ObservedObject var run: ReviewRun
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(desk.pane.rawValue).font(.headline)
                Spacer()
                if desk.pane == .evidence && !desk.example {
                    if desk.indexing { ProgressView().controlSize(.small) }
                    else {
                        if !desk.sourceNames.isEmpty || !run.evidence.isEmpty {
                            Button("Clear sources") { desk.clearSources() }
                        }
                        Button("Add sources…") { desk.modal = .sources }
                    }
                } else if desk.pane == .saved && !desk.meeting.saved.isEmpty {
                    Button("Copy all") { desk.copy(desk.meeting.saved.joined(separator: "\n")) }
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    switch desk.pane {
                    case .evidence:
                        let hits = run.turnID == nil ? desk.meeting.cue?.hits ?? [] : []
                        if desk.example {
                            Text("Fictional practice material. Start a new meeting to use your own sources.").foregroundStyle(.secondary)
                        } else if !desk.sourceNames.isEmpty {
                            DisclosureGroup("Sources in use (\(desk.sourceNames.count))") {
                                ForEach(Array(desk.sourceNames.enumerated()),id:\.offset) { _,name in
                                    Text(name).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                                }
                            }
                        }
                        if run.turnID != nil {
                            if run.evidence.isEmpty && !run.busy { Text("Conversation only").font(.headline) }
                            if let limitation = run.limitation { Text(limitation).foregroundStyle(.secondary) }
                            ForEach(run.evidence,id:\.self) { item in
                                Text(verbatim:item).font(.readingBody).lineSpacing(2).textSelection(.enabled)
                            }
                        } else if hits.isEmpty && !desk.indexing {
                            Text(desk.sourceNames.isEmpty && !desk.example ? "No sources in use. I can use the conversation alone or match a project when its name comes up." : "Matching excerpts will appear here when a question comes up.")
                        }
                        ForEach(hits) { hit in
                            VStack(alignment: .leading, spacing: 4) {
                                Label(hit.source + (desk.example ? "" : "  ·  Line \(hit.line)"), systemImage: "doc.text")
                                    .font(.callout.weight(.semibold))
                                Text(hit.text).font(.readingBody).lineSpacing(3).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Text("Matches are references. Check the source before relying on them. " + desk.modelStatus)
                            .font(.caption).foregroundStyle(.secondary)
                    case .transcript:
                        if desk.meeting.history.isEmpty { Text("Your conversation will appear here, newest first.") }
                        ForEach(desk.meeting.turns.reversed()) { turn in
                            TranscriptLine(desk:desk,record:desk.current,turn:turn)
                        }
                    case .saved:
                        if desk.meeting.saved.isEmpty { Text("Bookmark a question to keep it here during this meeting.") }
                        ForEach(desk.meeting.saved, id: \.self) { text in
                            HStack(alignment: .firstTextBaseline) {
                                Text(text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                                Spacer()
                                Button { desk.bookmark(text) } label: { Image(systemName: "bookmark.slash") }
                                    .accessibilityLabel("Remove saved question")
                            }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(height: 152)
        }.padding(.horizontal, 24).padding(.vertical, 14)
    }
}

struct EntrySheet: View {
    @ObservedObject var desk: Desk
    let kind: Desk.Sheet
    @State private var content = ""
    @State private var name = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch kind {
            case .listen:
                Text("Listen on this Mac").font(.title2.weight(.medium))
                Picker("Audio source", selection: $desk.input) {
                    ForEach(AudioSource.allCases, id: \.self) { input in Text(input.rawValue) }
                }.pickerStyle(.segmented).labelsHidden()
                Text(desk.input.instructions)
                Toggle(desk.waitingForMemory ? "Save when Memory unlocks" : "Save transcript, challenges and evidence in Memory",
                       isOn:$desk.retaining).disabled(!desk.meeting.turns.isEmpty)
                if desk.retaining { MemoryAccessRow(desk:desk) }
                Text("Get everyone’s consent before starting. Share only the demo window so your questions stay private.").fontWeight(.medium)
                Text("US English · On-device speech recognition · No audio files saved").font(.caption).foregroundStyle(.secondary)
            case .project:
                Text("Local project").font(.title2)
                Text("Use a distinct name for related calls. This links local history without searching external sources.")
                TextField("Project name",text:$name).textFieldStyle(.roundedBorder)
            case .sources:
                Text("Add meeting evidence").font(.title2.weight(.medium))
                Text("Paste a decision, mapping or requirement. Write one fact per line, with its date if relevant. Keep credentials and personal details out.")
                TextField("Source name", text: $name).textFieldStyle(.roundedBorder)
                editor
                Button("Choose files instead…") {
                    dismiss()
                    DispatchQueue.main.async { desk.pickFiles() }
                }
            case .replay:
                Text("Replay a transcript").font(.title2.weight(.medium))
                Text("Paste Granola’s copied transcript or one speaker turn per line. Each click reveals one turn to the coach. Replay starts a separate session with your manual sources. It won’t be saved.")
                editor
            }
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                switch kind {
                case .listen:
                    Button("Start listening") { desk.begin() }.buttonStyle(.borderedProminent)
                case .project:
                    Button("Use project") { desk.setLocalProject(name); dismiss() }
                        .disabled(name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty).keyboardShortcut(.defaultAction)
                case .sources:
                    Button("Add note") {
                        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        desk.addNote(content, name: label.isEmpty ? "Note \(desk.sourceNames.count+1)" : label)
                        dismiss()
                    }.disabled(invalid).keyboardShortcut(.defaultAction)
                case .replay:
                    Button("Begin replay") {
                        desk.startReplay(content)
                        dismiss()
                    }.disabled(invalid).keyboardShortcut(.defaultAction)
                }
            }
        }.fixedSize(horizontal: false, vertical: true).padding(22).frame(width: 423)
    }

    private var invalid: Bool {
        content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || content.utf8.count > 1_000_000
    }

    private var editor: some View {
        VStack(alignment: .leading) {
            TextEditor(text: $content).font(.body).frame(height: 136).padding(7)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .accessibilityLabel(kind == .sources ? "Reference text" : "Transcript text")
            if content.utf8.count > 1_000_000 { Text("Use less than 1 MB.").foregroundStyle(.red) }
        }
    }
}
