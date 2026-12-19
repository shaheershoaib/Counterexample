import SwiftUI
import Engine
import ApplicationServices

struct CheckView: View {
    @ObservedObject var desk: Desk
    @ObservedObject var check: Investigation
    @ObservedObject var models: ReviewSettings
    @ObservedObject var run: ReviewRun
    @State private var help = false

    private var showLocalSuggestions: Bool {
        models.provider == .apple && !run.busy && run.error.isEmpty && run.answer.isEmpty
    }

    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text("Check a claim").font(.readingTitle)
                Spacer()
                Button { help.toggle() } label: {
                    Label(check.shortcutAvailable ? Selection.shortcut : "Shortcut unavailable",systemImage:"keyboard")
                }.buttonStyle(.borderless).popover(isPresented:$help) { instructions }
            }
            ZStack(alignment:.topLeading) {
                TextEditor(text:Binding(get:{ check.text },set:{ check.resetResult(); check.text = $0 }))
                    .font(.readingBody).lineSpacing(3).scrollContentBackground(.hidden).padding(10)
                    .accessibilityLabel("Text to investigate")
                if check.text.isEmpty {
                    Text("Paste a statement, requirement or promise…").foregroundStyle(.secondary)
                        .font(.readingBody).padding(.horizontal,15).padding(.vertical,11).allowsHitTesting(false)
                }
            }.frame(height:check.cue == nil && check.report == nil && !check.searching ? 106 : 72)
                .background(.primary.opacity(0.04),in:RoundedRectangle(cornerRadius:14))
                .overlay(RoundedRectangle(cornerRadius:14).stroke(.quaternary))
            HStack {
                Menu {
                    Button("Detect project") { setProject("") }
                    Button("Text only") { setProject("-") }
                    Divider()
                    ForEach(desk.availableScopes,id:\.self) { item in
                        Button(item.replacingOccurrences(of:"github:",with:"GitHub · ").replacingOccurrences(of:"custom:",with:"Local · ").replacingOccurrences(of:"local:",with:"Folder · ")) { setProject(item) }
                    }
                } label: {
                    Label(projectTitle,systemImage:"folder").lineLimit(1).truncationMode(.middle)
                }.frame(maxWidth:210,alignment:.leading)
                Spacer()
                if !check.text.isEmpty || !check.notice.isEmpty { Button("Clear") { check.clear() } }
                Button(models.checkAction) { check.analyze(check.text,desk:desk,explicit:true) }
                    .keyboardShortcut(.return,modifiers:.command).buttonStyle(.borderedProminent)
                    .disabled(run.busy || check.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                    .popover(isPresented:$check.showingPreview) {
                        ModelReviewView(settings:models,original:check.reviewPreview,material:check.material)
                    }
            }
            VStack(alignment:.leading,spacing:4) {
                Label(models.provider.rawValue + " · " + models.modelLabel,
                      systemImage:models.provider == .apple ? "laptopcomputer" : "network")
                    .lineLimit(1).truncationMode(.middle).font(.callout.weight(.medium))
                if !models.ready {
                    Text("Add the API key and model ID in AI settings.").font(.callout).foregroundStyle(.secondary)
                } else if models.provider != .apple {
                    let included = check.preference == "-" ? "Only this claim" : desk.workRoot == nil || models.previewsCheck
                        ? "Claim and relevant excerpts" : "Claim, relevant excerpts and matching Git evidence"
                    Text(included).font(.callout).foregroundStyle(.secondary)
                }
            }
            if !check.notice.isEmpty {
                Text(check.notice).font(.callout).fixedSize(horizontal:false,vertical:true)
            }
            if check.cue != nil || check.report != nil || check.searching || run.busy || !run.error.isEmpty || !run.answer.isEmpty {
                Divider()
                ScrollView {
                    VStack(alignment:.leading,spacing:14) {
                        if check.searching || check.thinking {
                            HStack {
                                ProgressView().controlSize(.small)
                                Text(check.searching && !check.status.isEmpty ? check.status : check.searching ? "Looking for project evidence…" : "Thinking on this Mac…")
                            }.font(.callout).foregroundStyle(.secondary)
                        }
                        AdvisorStatus(run:run,settings:models)
                        if !run.answer.isEmpty {
                            if models.provider == .apple {
                                Text(verbatim:run.answer).font(.readingBody).textSelection(.enabled)
                            } else {
                                AssessmentText(run:run)
                            }
                            if let question = run.question {
                                Button("Copy question") { desk.copy(question) }.buttonStyle(.borderless)
                            }
                        } else if !showLocalSuggestions {
                            if !check.searching && !run.busy {
                                if run.error.isEmpty && models.ready {
                                    Text(models.previewsCheck ? "Preview the request before sending." : "Select Investigate to review this claim.").foregroundStyle(.secondary)
                                } else if !run.error.isEmpty {
                                    ModelReviewButton(settings:models,preview:check.reviewPreview,material:check.material)
                                        .id(check.reviewID)
                                }
                            }
                        } else if !check.searching && (check.assessment != nil || !check.question.isEmpty) {
                            HStack {
                                Text("Local · " + (check.assessment?.verdict.rawValue ?? "Question to ask")).font(.callout.weight(.semibold)).foregroundStyle(.secondary)
                                Spacer()
                                ModelReviewButton(settings:desk.models,preview:check.reviewPreview,material:check.material)
                                    .id(check.reviewID)
                                if !check.question.isEmpty {
                                    Button { desk.copy(check.question) } label: { Image(systemName:"doc.on.doc") }
                                        .buttonStyle(.borderless).accessibilityLabel("Copy question")
                                }
                            }
                            if let reason = check.assessment?.reason ?? check.cue?.rationale, !reason.isEmpty {
                                Text(reason).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                            }
                            if !check.question.isEmpty {
                                Text(check.question).font(.questionTitle).lineSpacing(2).textSelection(.enabled)
                            }
                        }
                        if let report = check.report {
                            deployment(report)
                        } else if check.cue != nil && !check.searching {
                            ordinary
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(.bottom,8)
                }.frame(height:check.report != nil || check.cue == nil ? 340 : 275)
            } else {
                Divider()
                Text("From another app").font(.headline)
                Text("Select text and press Control + Option + Command + C. You can also choose Services → Check with Counterexample.")
                    .fixedSize(horizontal:false,vertical:true)
                if !AXIsProcessTrusted() { settingsButton }
                Button("Try a sample claim") {
                    check.clear()
                    check.analyze("Every refund is approved automatically.",desk:desk)
                }.buttonStyle(.borderless)
            }
            Label(check.preference == "-" ? "Text only stays on until you choose a project or restart the app." : "Check stays out of Memory. Use Text only to skip project lookups.",systemImage:"lock")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }.padding(24)
    }

    @ViewBuilder private var ordinary: some View {
        if !check.candidates.isEmpty && run.sources.isEmpty && !run.busy {
            VStack(alignment:.leading,spacing:8) {
                Text("Matching projects").font(.headline)
                ForEach(check.candidates,id:\.self) { scope in
                    Button { setProject(scope) } label: {
                        HStack {
                            Label(Investigation.name(scope),systemImage:"folder").lineLimit(1)
                            Spacer()
                            Text(scope.hasPrefix("github:")
                                 ? "GitHub · " + String(scope.dropFirst(7).prefix { $0 != "/" })
                                 : scope.hasPrefix("custom:") ? "Local" : "Folder")
                                .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                            Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)
                        }.padding(.vertical,3).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(scope).accessibilityLabel(scope)
                }
            }
        }
        if showLocalSuggestions {
            if !check.assumption.isEmpty { line("Assumption to test",check.assumption) }
            if let insight = check.insight { line("Possible exception",insight.exception) }
        }
        let hits = check.cue?.hits ?? []
        if !hits.isEmpty {
            Text("Related evidence").font(.headline)
            ForEach(hits) { hit in EvidenceLine(hit:hit) }
        } else if !check.searching && showLocalSuggestions && check.candidates.isEmpty {
            Text("No supporting excerpt found. Treat this as a question to explore.").foregroundStyle(.secondary)
        }
        if !check.searching && !check.status.isEmpty && run.sources.isEmpty && !run.busy { Text(check.status).font(.callout).foregroundStyle(.secondary) }
    }

    @ViewBuilder private func deployment(_ report: DeploymentDiscovery.Report) -> some View {
        VStack(alignment:.leading,spacing:5) {
            Text(report.coverage.joined(separator:"   •   ")).font(.callout.weight(.medium))
            Text(report.basis).foregroundStyle(.secondary)
        }
        if !report.matches.isEmpty {
            Text("Candidate projects (\(report.projectCount))").font(.headline)
            facts(report.matches)
        }
        if showLocalSuggestions && !report.notes.isEmpty && check.assessment?.verdict != .accept {
            Divider()
            Text("What to verify").font(.headline)
            ForEach(report.notes,id:\.self) { note in Text(note).textSelection(.enabled) }
        }
        if !report.other.isEmpty {
            DisclosureGroup("Other deployment entries (\(report.other.count))") {
                facts(report.other)
            }
        }
    }

    private func facts(_ facts: [DeploymentDiscovery.Fact]) -> some View {
        ForEach(facts.indices,id:\.self) { index in
            let fact = facts[index]
            VStack(alignment:.leading,spacing:4) {
                if let url = fact.link {
                    Link(destination:url) { Label(fact.name,systemImage:"arrow.up.right.square") }
                } else {
                    Text(fact.name).fontWeight(.medium)
                }
                Text(fact.source).font(.caption).foregroundStyle(.secondary)
                Text(fact.detail).textSelection(.enabled)
            }.fixedSize(horizontal:false,vertical:true)
        }
    }

    private var instructions: some View {
        VStack(alignment:.leading,spacing:12) {
            Text("Check selected text").font(.headline)
            Text(check.shortcutAvailable ? "Press ⌃⌥⌘C while text is selected in another app. The shortcut needs Accessibility access for Counterexample." : "Another app may be using ⌃⌥⌘C. Use Services or paste your selection here.")
            Text("If an app doesn’t expose its selection, use its Services menu or paste here. Protected fields are skipped.")
            if !AXIsProcessTrusted() { settingsButton }
        }.padding().frame(width:305)
    }

    private var settingsButton: some View {
        Button("Open Accessibility settings") {
            if let url = URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
        }
    }

    private var projectTitle: String {
        if check.preference == "-" { return "Text only" }
        if let report = check.report, check.preference.isEmpty { return report.projectCount == 1 ? report.matches.first?.name ?? "Detect project" : "\(report.projectCount) candidates" }
        if let scope = check.scope { return Investigation.name(scope) }
        return check.preference.isEmpty ? "Detect project" : Investigation.name(check.preference)
    }

    private func setProject(_ choice: String) {
        check.preference = choice
        if !check.text.isEmpty { check.analyze(check.text,desk:desk) }
    }

    private func line(_ label: String, _ value: String) -> some View {
        VStack(alignment:.leading,spacing:4) {
            Text(label).font(.callout.weight(.semibold)).foregroundStyle(.secondary)
            Text(value).textSelection(.enabled)
        }
    }
}
