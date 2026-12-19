import SwiftUI
import Engine

@MainActor
final class ReviewSettings: ObservableObject {
    @Published var provider = ModelReview.Provider.apple
    @Published private var models: [ModelReview.Provider:String] = [.openAI:"gpt-5.4-mini",.anthropic:"claude-sonnet-4-6"]
    @Published private var keys: [ModelReview.Provider:String] = [:]
    func containsKey(in preview: String) -> Bool {
        keys.values.contains {
            let key = $0.trimmingCharacters(in:.whitespacesAndNewlines)
            return !key.isEmpty && (model.contains(key) || preview.contains(key))
        }
    }

    var model: String {
        get { models[provider] ?? "" }
        set { models[provider] = newValue }
    }
    var key: String {
        get { keys[provider] ?? "" }
        set { keys[provider] = newValue }
    }
}

@MainActor
final class ReviewRun: ObservableObject {
    @Published private(set) var busy = false
    @Published private(set) var answer = ""
    @Published private(set) var error = ""
    private var task: Task<Void,Never>?
    var perform: (ModelReview.Provider,String,String,String) async throws -> String = { provider,model,key,preview in
        try await ModelReview().review(provider:provider,model:model,apiKey:key,preview:preview)
    }

    func cancel() {
        task?.cancel()
        task = nil
        busy = false
        answer = ""
        error = ""
    }

    func start(_ settings: ReviewSettings, preview: String) {
        guard !busy else { return }
        cancel()
        guard !settings.containsKey(in:preview) else {
            error = "Remove the API key from the model ID or request."
            return
        }
        busy = true
        let provider = settings.provider, key = settings.key, model = settings.model
        task = Task { [weak self,perform] in
            do {
                try Task.checkCancellation()
                let result = try await perform(provider,model,key,preview)
                guard !Task.isCancelled else { return }
                self?.answer = result
            } catch {
                guard !Task.isCancelled else { return }
                self?.error = (error as? ModelReview.Failure)?.localizedDescription ?? "Review interrupted."
            }
            self?.busy = false
        }
    }
}

struct ModelReviewButton: View {
    let settings: ReviewSettings
    let preview: String
    @State private var opened = false

    var body: some View {
        Button { opened = true } label: {
            Label("Review with AI",systemImage:"sparkles")
        }.buttonStyle(.borderless)
            .popover(isPresented:$opened) {
                ModelReviewView(settings:settings,preview:preview)
            }
            .onChange(of:preview) { opened = false }
    }
}

private struct ModelReviewView: View {
    @ObservedObject var settings: ReviewSettings
    @StateObject private var run = ReviewRun()
    @State var preview: String
    @Environment(\.dismiss) private var dismiss

    private var local: Bool { settings.provider == .apple }

    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text("Review with AI").font(.title2.weight(.semibold))
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if !run.answer.isEmpty {
                Text(settings.provider.rawValue + (local ? " · On this Mac" : " · " + settings.model))
                    .font(.callout).foregroundStyle(.secondary)
                ScrollView {
                    Text(verbatim:run.answer).textSelection(.enabled)
                        .frame(maxWidth:.infinity,alignment:.leading)
                }.frame(height:280)
                Text("Check the assessment against the original sources. It stays out of Memory.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                Button("Review another way") { run.cancel() }
            } else {
                Picker("Model",selection:$settings.provider) {
                    ForEach(ModelReview.Provider.allCases,id:\.self) { option in
                        Text(option.rawValue).tag(option)
                    }
                }.pickerStyle(.segmented).labelsHidden().disabled(run.busy)
                if !local {
                    HStack {
                        TextField("Model ID",text:$settings.model).accessibilityLabel("Model ID")
                        SecureField("Provider API key",text:$settings.key)
                        Button("Forget key") { settings.key = "" }.disabled(settings.key.isEmpty)
                    }.disabled(run.busy)
                    Text("This key stays in memory until you forget it or quit. The provider may charge for this request.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }
                Text(local ? "Edit the on-device request" : "Review everything sent to " + settings.provider.rawValue)
                    .font(.headline)
                TextEditor(text:$preview).font(.body).padding(6)
                    .background(Color(nsColor:.textBackgroundColor),in:RoundedRectangle(cornerRadius:6))
                    .frame(height:205).disabled(run.busy).accessibilityLabel("Editable request")
                if !run.error.isEmpty { Text(run.error).foregroundStyle(.red).fixedSize(horizontal:false,vertical:true) }
                HStack {
                    if run.busy {
                        ProgressView().controlSize(.small)
                        Text("Reviewing…")
                        Spacer()
                        Button("Cancel") { run.cancel() }
                    } else {
                        Label(local ? "On this Mac" : "Remove confidential text first",systemImage:local ? "laptopcomputer" : "network")
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button(local ? "Review on Mac" : "Send once to " + settings.provider.rawValue) {
                            run.start(settings,preview:preview)
                        }.buttonStyle(.borderedProminent)
                            .disabled(preview.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ||
                                      (!local && (settings.key.isEmpty || settings.model.isEmpty)))
                    }
                }
            }
        }.padding(18).frame(width:435)
            .onChange(of:settings.provider) { run.cancel() }
            .onDisappear { run.cancel() }
    }
}
