import SwiftUI
import Engine

struct MeetingAI: View {
    @ObservedObject var desk: Desk
    @ObservedObject var settings: ReviewSettings
    @ObservedObject var run: ReviewRun

    var body: some View {
        VStack(alignment:.leading,spacing:6) {
            HStack {
                if settings.canAdvise {
                    if settings.automaticLive && settings.liveEnabled {
                        Label(settings.provider.rawValue + " is on",systemImage:"sparkles")
                        Spacer()
                        Button("Pause AI") { settings.liveEnabled = false }
                            .help("Stop reviewing this meeting and clear temporary responses")
                    } else {
                        Toggle("Use " + settings.provider.rawValue + " for this meeting",isOn:$settings.liveEnabled)
                            .toggleStyle(.switch).controlSize(.small)
                        Spacer()
                    }
                    if let last = desk.meeting.turns.last, !run.busy,
                       run.advice(for:last.id) == nil || !run.error.isEmpty || (run.turnID == last.id && run.canRetryWork) {
                        Button(run.error.isEmpty && !run.canRetryWork ? "Review latest" : "Retry") { desk.reviewLastTurn() }
                            .disabled(desk.folderAccess == .checking && run.canRetryWork)
                            .help("Enable AI for this meeting and review the latest statement")
                    }
                } else if settings.ready {
                    Text("Preview before sharing").foregroundStyle(.secondary)
                    Spacer()
                    if !desk.livePreview.isEmpty {
                        ModelReviewButton(settings:settings,preview:desk.livePreview,material:desk.liveMaterial)
                    } else if let turn = desk.meeting.turns.last {
                        Button("Preview in Check") { desk.receive(Selection(text:turn.text,notice:nil)) }
                    }
                } else {
                    Text("AI is off").foregroundStyle(.secondary)
                    Button("Set up " + settings.provider.rawValue) { desk.showingSettings = true }
                }
            }.font(.callout.weight(.medium))
            if settings.liveEnabled && desk.folderAccess == .checking {
                Text("Checking Git folder access…").font(.caption).foregroundStyle(.secondary)
            }
            if settings.canAdvise && !settings.liveEnabled {
                Text(settings.provider == .apple ? "Review runs on this Mac." :
                     "Enabling AI or reviewing shares this meeting’s recent turns and matching evidence with " + settings.provider.rawValue + ".")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
        }
    }
}

struct TypedConversation: View {
    @ObservedObject var desk: Desk
    @ObservedObject var settings: ReviewSettings
    @ObservedObject var run: ReviewRun
    let ink: Color
    @State private var nearBottom = true

    var body: some View {
        MeetingAI(desk:desk,settings:settings,run:run).padding(.horizontal,24).padding(.vertical,12)
        Divider()
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment:.leading,spacing:16) {
                    if desk.meeting.turns.isEmpty {
                        Text("What came up?").font(.readingTitle)
                        Text(settings.liveEnabled ? "Enter a statement below. Any suggested reply will appear with it." :
                             "Type a statement below. Turn on AI for suggested replies.")
                            .font(.readingBody).foregroundStyle(.secondary)
                    }
                    ForEach(desk.meeting.turns) { turn in
                        VStack(alignment:.leading,spacing:10) {
                            Text(turn.label(desk.meeting.names)).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            Text(verbatim:turn.text).font(.readingBody).lineSpacing(2).textSelection(.enabled)
                            if let advice = run.advice(for:turn.id) {
                                response(advice,current:run.turnID == turn.id)
                            } else {
                                Text("No AI review for this turn").font(.callout).foregroundStyle(.secondary)
                            }
                        }.frame(maxWidth:.infinity,alignment:.leading)
                        if turn.id != desk.meeting.turns.last?.id { Divider() }
                    }
                    AdvisorStatus(run:run,settings:settings)
                    Color.clear.frame(height:1).id("latest")
                }.padding(.horizontal,24).padding(.top,16)
            }
            .defaultScrollAnchor(.bottom,for:.initialOffset)
            .onScrollGeometryChange(for:Bool.self) {
                $0.contentSize.height - $0.visibleRect.maxY < 54
            } action: { _,atEnd in nearBottom = atEnd }
            .onChange(of:desk.meeting.turns.last?.id) {
                if nearBottom || desk.meeting.turns.last?.speaker == .typed { reader.scrollTo("latest",anchor:.bottom) }
            }
            .onChange(of:run.checkingExample) {
                if run.checkingExample && nearBottom { reader.scrollTo("latest",anchor:.bottom) }
            }
            .onChange(of:run.busy) {
                if !run.busy && nearBottom { reader.scrollTo("latest",anchor:.bottom) }
            }
        }
    }

    @ViewBuilder private func response(_ advice: TurnAdvice, current: Bool) -> some View {
        if let line = advice.line {
            let ask = line.hasSuffix("?")
            HStack {
                Label(advice.raised ? (ask ? "Asked" : "Said") : advice.prepared ? "Say why" : (ask ? "Ask this" : "Say this"),systemImage:"bubble.left")
                    .font(.callout.weight(.semibold)).foregroundStyle(ink)
                Spacer()
                Button("Copy") { desk.copy(line) }.buttonStyle(.borderless)
                if current {
                    Button(ask ? "Asked" : "Said") { desk.asked() }
                    Button("Dismiss") { desk.meeting.dismiss(); desk.refresh() }
                }
            }.controlSize(.small)
            Text(verbatim:line).font(current ? .questionTitle : .system(size:18,weight:.medium,design:.serif))
                .lineSpacing(2).fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
        }
        if !advice.reason.isEmpty {
            Text(verbatim:advice.reason).font(.readingBody).foregroundStyle(.secondary)
                .lineSpacing(2).fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
        }
        if let change = advice.change {
            MatchedChange(change:change).id(change.reference)
        }
        if let detail = advice.investigation {
            InvestigatedExample(detail:detail,copy:desk.copy,primaryChange:advice.change)
        } else if let example = advice.example {
            PreparedExample(text:example,copy:desk.copy).id(example)
        }
        if !advice.status.isEmpty && (!current || run.quiet) {
            Text(advice.status).font(.callout).foregroundStyle(.secondary)
        }
        if !current, let limitation = advice.limitation {
            Text(limitation).font(.callout).foregroundStyle(.secondary)
        }
        if !advice.evidence.isEmpty {
            DisclosureGroup("Evidence (\(advice.evidence.count))") {
                ForEach(advice.evidence,id:\.self) { item in
                    Text(verbatim:item).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading).padding(.top,6)
                }
            }.font(.callout)
        } else if !advice.reason.isEmpty {
            Text("Conversation only").font(.caption).foregroundStyle(.secondary)
        }
    }
}
