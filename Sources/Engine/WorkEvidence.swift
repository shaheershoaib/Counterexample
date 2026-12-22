import Darwin
import Foundation
import OSLog
import Security

/// Local tracking refs are snapshots. Neither timestamps nor workflow definitions prove delivery.
public enum WorkEvidence {
    public static func external(_ text: String) -> Bool {
        text.contains(#/(?i)\b(?:(?:on|at|from)\s+(?:their|his|her|my|the (?:client|customer)(?:'|’)s)\s+(?:own )?(?:end|side)|(?:their|his|her|my own|the (?:client|customer)(?:'|’)s)\s+(?:own |internal |separate )?(?:system|app|application|environment|repository|repo|codebase|platform|project|tool|website|stack)|outside (?:of )?our (?:system|project|repo|codebase))\b/#)
    }

    private struct Change {
        let name: String
        let author: String
        let date: String
        let sha: String
        var files: [String]
        var added: Set<String> = []
        var responsePath: String?
    }

    public static func inspect(root: URL, claim: String, project: String?, repositories: [String]) async -> [(String,String)] {
        await snapshot(root:root,claim:claim,project:project,repositories:repositories,live:false).records
    }

    public struct Index: Sendable {
        fileprivate let root: URL
        fileprivate var entries: [String:Entry] = [:]
    }

    fileprivate struct Entry: Sendable {
        let head: String
        let authors: String
        let edits: Edits?
    }

    fileprivate struct Edits: Sendable {
        let history: String
        var byRevision: [String:Substring] = [:]
    }

    // Keep only the two bounded metadata inventories, never a patch or a transcript.
    public static func prepare(root: URL, project: String?, repositories: [String]) async -> Index {
        let task = Task.detached(priority:.utility) {
            var index = Index(root:root)
            let scan = Lookup(root:root,live:true,deadline:.now() + .seconds(3))
            let candidates = scan.trusted(MeetingContext.projects(root:root),catalog:repositories,families:[])
            guard candidates.count <= 12 else { return index }
            for name in candidates where project == nil || name.lowercased() == project?.lowercased() ||
                MeetingContext.key(for:name) == project?.lowercased() {
                guard scan.active, scan.indexable(name), let head = scan.revision(name),
                      let authors = scan.authors(name,at:head) else { continue }
                index.entries[name] = Entry(head:head,authors:authors,edits:scan.recentEdits(name,at:head))
            }
            return index
        }
        return await withTaskCancellationHandler(operation:{ await task.value },onCancel:{ task.cancel() })
    }

    public struct ScreenChange: Sendable, Equatable {
        public let screen: String
        public let trail: [String]
        public let observed: String
        public let context: String
        public let reference: String
        public internal(set) var action: String? = nil
    }

    public struct Snapshot {
        public internal(set) var changes: [String:ScreenChange] = [:]
        public internal(set) var controlSource: String?
        public internal(set) var usedIndex = false
        var indexedDiffs = 0
        public let records: [(String,String)]
        public let limitation: String?
        public let canRetry: Bool
        public var investigate: (@Sendable () async -> [(String,String)])?
        public init(_ records: [(String,String)], limitation: String? = nil, canRetry: Bool = false,
                    investigate: (@Sendable () async -> [(String,String)])? = nil) {
            self.investigate = investigate
            self.records = records
            self.limitation = limitation
            self.canRetry = canRetry
        }
    }

    // Trigger the OS permission decision without opening a repository or saving a listing.
    public static func canList(_ root: URL) -> Bool {
        guard root.isFileURL else { return false }
        let fd = open(root.path,O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard fd >= 0 else { return false }
        guard let directory = fdopendir(fd) else { close(fd); return false }
        defer { closedir(directory) }
        errno = 0
        return readdir(directory) != nil || errno == 0
    }

    public static func snapshot(root: URL, claim: String, project: String?, repositories: [String], live: Bool, index: Index? = nil) async -> Snapshot {
        guard !external(claim) else { return Snapshot([],limitation:"The work was described as external.") }
        let worker = Task.detached(priority:.userInitiated) {
            let start = DispatchTime.now()
            var lookup = Lookup(root:root,live:live,deadline:live ? start + .milliseconds(1200) : .now() + .seconds(3))
            if live, index?.root == root { lookup.index = index }
            let docs = await lookup.evidence(String(claim.prefix(6000)),project:project,catalog:repositories)
            let elapsed = (DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000
            let indexed = lookup.indexedDiffs
            Logger().info("work.lookup sources=\(docs.count) elapsed_ms=\(elapsed) indexed_diffs=\(indexed) cancelled=\(Task.isCancelled)")
            if Task.isCancelled { return Snapshot([]) }
            if !lookup.active {
                let verified = live ? [] : docs
                return Snapshot(verified,limitation:verified.isEmpty ? "Git lookup timed out before a match could be verified." : "Git lookup reached its time limit. Showing verified matches only.",canRetry:true)
            }
            var result = Snapshot(docs,limitation:lookup.limitation)
            result.usedIndex = lookup.usedIndex
            result.indexedDiffs = indexed
            result.changes = lookup.screenChanges
            result.controlSource = lookup.controlSource
            if live, let change = lookup.matched {
                guard let head = lookup.heads[change.name],
                      !lookup.trusted([change.name],catalog:repositories,families:[]).isEmpty,
                      lookup.revision(change.name) == head else {
                    if Task.isCancelled { return Snapshot([]) }
                    return Snapshot([],limitation:"Git history could not be verified. Try again.",canRetry:true)
                }
                let names = lookup.scope, files = lookup.tracePaths
                result.investigate = {
                    let task = Task.detached(priority:.utility) {
                        let scan = Lookup(root:root,live:true,deadline:.now() + .milliseconds(1100))
                        return scan.trace(change,head:head,names:names,catalog:repositories,paths:files)
                    }
                    return await withTaskCancellationHandler(operation:{ await task.value },onCancel:{ task.cancel() })
                }
            }
            return result
        }
        return await withTaskCancellationHandler(operation:{ await worker.value },onCancel:{ worker.cancel() })
    }

    // /usr/bin/git is a developer-tools launcher. Its first lookup can exhaust the Live deadline.
    static func gitExecutable(paths: [String] = ["/Applications/Xcode.app/Contents/Developer/usr/bin/git",
                                                 "/Library/Developer/CommandLineTools/usr/bin/git"]) -> URL {
        for path in paths {
            let url = URL(fileURLWithPath:path).resolvingSymlinksInPath()
            guard url.path.wholeMatch(of:#//(?:Applications/Xcode[A-Za-z0-9_.-]*\.app/Contents/Developer|Library/Developer/CommandLineTools)/usr/bin/git/#) != nil else { continue }
            var part = url, info = stat()
            while part.path != "/", lstat(part.path,&info) == 0, info.st_uid == 0,
                  info.st_mode & S_IFMT == (part == url ? S_IFREG : S_IFDIR),
                  info.st_mode & 0o022 == 0 || (part.path == "/Applications" && info.st_gid == 80 && info.st_mode & 0o002 == 0) {
                part.deleteLastPathComponent()
            }
            if part.path == "/", access(url.path,X_OK) == 0, isAppleGit(url) { return url }
        }
        return URL(fileURLWithPath:"/usr/bin/git")
    }

    static func isAppleGit(_ url: URL) -> Bool {
        var code: SecStaticCode?, requirement: SecRequirement?
        guard SecRequirementCreateWithString("anchor apple and identifier \"com.apple.git\"" as CFString,
                                             [],&requirement) == errSecSuccess, let requirement,
              SecStaticCodeCreateWithPath(url as CFURL,[],&code) == errSecSuccess, let code else { return false }
        return SecStaticCodeCheckValidity(code,SecCSFlags(rawValue:kSecCSCheckAllArchitectures),requirement) == errSecSuccess
    }

    private struct Lookup {
        let executable = WorkEvidence.gitExecutable()
        let root: URL
        let live: Bool
        let deadline: DispatchTime
        var active: Bool { !Task.isCancelled && DispatchTime.now() < deadline }

        var screenChanges: [String:ScreenChange] = [:]
        var controlSource: String?
        var matched: Change?
        var tracePaths: [String]?
        var heads: [String:String] = [:]
        var scope: [String] = []
        var index: Index?
        var usedIndex = false
        var indexedDiffs = 0

        func trusted(_ folders: [String], catalog: [String], families: Set<String>) -> [String] {
            let byName = Dictionary(grouping:catalog.map { $0.lowercased() }) { String($0.split(separator:"/").last ?? "") }
            return folders.filter { name in
                if !families.isEmpty, !families.contains(MeetingContext.key(for:name) ?? "") { return false }
                let matches = byName[name.lowercased()] ?? []
                guard active, name.wholeMatch(of:#/[A-Za-z0-9][A-Za-z0-9_.-]{1,63}/#) != nil,
                      catalog.isEmpty || matches.count == 1,
                      !name.contains(#/(?i)\b(?:archive[d]?|backup|copy|old|worktree[s]?)\b/#),
                      MeetingContext.excerpt(name) == name,
                      safeRepository(name),
                      let origin = MeetingContext.repository(in:root.appendingPathComponent(name))?.lowercased(),
                      origin.split(separator:"/").last.map(String.init) == name.lowercased() else { return false }
                return catalog.isEmpty || matches.first?.lowercased() == origin
            }
        }

        func revision(_ name: String) -> String? {
            guard let raw = git(name,["rev-parse","--verify","refs/remotes/origin/HEAD^{commit}"]) else { return nil }
            let head = raw.trimmingCharacters(in:.whitespacesAndNewlines)
            return head.wholeMatch(of:#/[0-9a-f]{40}/#) != nil ? head : nil
        }

        // A shallow boundary or a graft can change parentage without moving HEAD.
        func indexable(_ name: String) -> Bool {
            let dir = root.appendingPathComponent(name).appendingPathComponent(".git")
            var info = stat()
            return ["shallow","info/grafts"].allSatisfy {
                lstat(dir.appendingPathComponent($0).path,&info) != 0 && errno == ENOENT
            }
        }

        func authors(_ name: String, at head: String) -> String? {
            git(name,["log","--no-merges","-512","--no-show-signature","--no-notes","--no-decorate",
                    "--no-color","--format=%H%x09%as%x09%an",head,"--"])
        }

        func paths(_ name: String, at head: String, status: Bool = false) -> String? {
            git(name,["log","-64","--no-merges","--no-show-signature","--no-notes","--no-decorate",
                    "--no-color","--no-renames","--no-ext-diff","--no-textconv",status ? "--name-status" : "--name-only","--diff-filter=AM",
                    "--format=%x00%H",head,"--"])
        }

        // The same non-merge revisions and AM statuses as diff-tree. Keep the
        // original ordered buffer for feature searches and slices for exact hits.
        func recentEdits(_ name: String, at head: String) -> Edits? {
            guard let history = paths(name,at:head,status:true) else { return nil }
            var edits = Edits(history:history)
            for record in history.split(separator:"\0") {
                guard active, let end = record.firstIndex(of:"\n"),
                      record[..<end].wholeMatch(of:#/[0-9a-f]{40}/#) != nil else { return nil }
                edits.byRevision[String(record[..<end])] = record[record.index(after:end)...]
            }
            return edits
        }

        // Keep the shared deadline. A missing repository could hide a competing match.
        func authorInventories(_ names: [String]) async -> [String:Entry]? {
            await withTaskGroup(of:(String,Entry)?.self) { group in
                var pending = names.makeIterator(), result = [String:Entry]()
                func enqueue(_ name: String) {
                    group.addTask {
                        guard let head = revision(name) else { return nil }
                        if let entry = index?.entries[name], entry.head == head { return (name,entry) }
                        guard let log = authors(name,at:head) else { return nil }
                        return (name,Entry(head:head,authors:log,edits:nil))
                    }
                }
                for _ in 0..<3 {
                    if let name = pending.next() { enqueue(name) }
                }
                for await item in group {
                    guard active, let (name,entry) = item else {
                        group.cancelAll()
                        return nil
                    }
                    result[name] = entry
                    if let name = pending.next() { enqueue(name) }
                }
                return result
            }
        }

        mutating func pathInventory(_ name: String) -> (history:String,withStatus:Bool)? {
            guard live else { return paths(name,at:"refs/remotes/origin/HEAD").map { ($0,false) } }
            guard let head = heads[name] ?? revision(name) else { return nil }
            heads[name] = head
            if let entry = index?.entries[name], entry.head == head, let history = entry.edits?.history {
                usedIndex = true
                return (history,true)
            }
            return paths(name,at:head).map { ($0,false) }
        }

        var limitation: String?
        mutating func evidence(_ input: String, project: String?, catalog: [String]) async -> [(String,String)] {
            guard active, root.isFileURL else { return [] }
            let words = Set(input.lowercased().split { !$0.isLetter }.map(String.init))
            let uiWork = !words.isDisjoint(with:["ui","ux","frontend","interface","prototype","mockup","layout","screen","screens","design","css"]) ||
                    input.localizedCaseInsensitiveContains("front end") || input.localizedCaseInsensitiveContains("front-end")
            let features = featureTerms(input)
            guard uiWork || (2...64).contains(features.count) else { return [] }
            let folders = MeetingContext.projects(root:root)
            guard active else { return [] }
            // The remote catalog can be missing or partial. A named local family still limits author matches.
            let catalogNames = catalog.compactMap { $0.split(separator:"/").last.map(String.init) }
            let families = MeetingContext.identifiers(in:input,projects:folders + catalogNames)
            guard project != nil || families.count <= 1 || (live && !catalog.isEmpty) else {
                limitation = "Several projects match. Choose a project to narrow the search."
                return []
            }
            let speaker = input.firstMatch(of:#/^([\p{L} .'-]{1,60}):\s*(?i:it took me|i|my|we)(?![\p{L}\p{N}_])/#)?.1
                .trimmingCharacters(in:.whitespaces).lowercased()
            let names = trusted(folders,catalog:catalog,families:project == nil ? families : [])
            guard (1...12).contains(names.count), active else {
                limitation = "No unambiguous set of trusted repositories. Check the project and folder."
                return []
            }
            scope = names
            let candidates = names.filter { name in project.map { $0.lowercased() == name.lowercased() } ?? true }
            if index != nil {
                for name in candidates where !indexable(name) { index?.entries.removeValue(forKey:name) }
            }
            limitation = "Repository history was unavailable. No work was attributed."
            var changes: [Change] = []
            let histories = live && uiWork ? await authorInventories(candidates) : nil
            for name in candidates where uiWork {
                let log: String
                if live {
                    guard let entry = histories?[name] else { return [] }
                    heads[name] = entry.head
                    if index?.entries[name]?.head == entry.head { usedIndex = true }
                    log = entry.authors
                } else {
                    guard let rows = authors(name,at:"refs/remotes/origin/HEAD") else { return [] }
                    log = rows
                }
                var matches = 0
                for row in log.split(separator:"\n") {
                    let fields = row.split(separator:"\t").map(String.init)
                    guard fields.count == 3,
                          let first = fields[2].lowercased().split(separator:" ").first, first.count >= 3,
                          speaker.map({ $0 == first || $0 == fields[2].lowercased() }) ?? words.contains(String(first)),
                          fields[0].wholeMatch(of:#/[0-9a-f]{40}/#) != nil,
                          fields[1].wholeMatch(of:#/\d{4}-\d{2}-\d{2}/#) != nil,
                          fields[2].wholeMatch(of:#/[\p{L} .'-]{3,60}/#) != nil,
                          !["the","app","team","user","demo","test","support","admin","build","dev","bot","will","may","can"].contains(String(first))
                    else { continue }
                    matches += 1
                    guard matches <= 6 else { break }
                    let paths: Substring
                    if let cached = histories?[name]?.edits?.byRevision[fields[0]] {
                        indexedDiffs += 1
                        paths = cached
                    } else {
                        guard let diff = git(name,["diff-tree","--root","-r","--no-commit-id","--no-renames","--no-ext-diff",
                                "--no-textconv","--name-status","--diff-filter=AM",fields[0],"--"]) else { return [] }
                        paths = diff[...]
                    }
                    let edits = paths.split(separator:"\n").filter { $0.hasPrefix("A\t") || $0.hasPrefix("M\t") }
                    let ui = edits.map { String($0.dropFirst(2)) }.filter { path in
                        path.contains(#/(?i)\.(tsx|jsx|vue|svelte|css|scss|html|swift|dart)$/#) && safePath(path) &&
                        (words.isDisjoint(with:["prototype","mockup","demo"]) || (name + "/" + path).contains(#/(?i)\b(prototype|demo|mockup|studio)\b/#))
                    }
                    if !ui.isEmpty {
                        var change = Change(name:name,author:fields[2],date:fields[1],sha:fields[0],files:ui,
                                            added:Set(edits.filter { $0.first == "A" }.map { String($0.dropFirst(2)) }))
                        if live, changes.count < 2 {
                            let routes = relatedRoutes(Set(edits.map { String($0.dropFirst(2)) }),for:change)
                            if routes.count == 1 { change.responsePath = routes.first }
                        }
                        changes.append(change)
                    }
                }
            }
            if changes.isEmpty && (2...64).contains(features.count) {
                return await matchingChange(in:candidates,features:features)
            }
            guard active, let first = changes.first else {
                limitation = "No matching change in the recent Git history checked."
                return []
            }
            guard changes.allSatisfy({ $0.name == first.name && $0.author == first.author }) else {
                limitation = "More than one author or repository matched. Choose a project to narrow the search."
                return []
            }
            limitation = nil
            let sample = Array(changes.prefix(2))
            let deltas = live ? editDetails(sample) : [:]
            var result: [(String,String)] = []
            for change in sample {
                let selected = deltas[change.sha]
                let paths = (selected?.file.map { [$0] } ?? Array(change.files.prefix(2))).map { path in
                    live ? (change.added.contains(path) ? "added " : "modified ") + path : path
                }.joined(separator:", ")
                let matched = change.author.split(separator:" ").first ?? ""
                let delta = selected?.detail ?? ""
                let title = "Git \(change.name) @ \(change.sha.prefix(8))"
                if let proof = selected?.proof { screenChanges[title] = proof }
                // Keep the local filename in Show change. Its wording can imply an edit the patch never made.
                let location = selected?.proof == nil ? " changed UI files including \(paths)." : "."
                result.append((title,"\(change.date) author match \(matched)\(location)\(delta) Selected edit. Effort unknown."))
            }
            var focus = sample.first { $0.responsePath.map($0.added.contains) == true } ?? first
            if let file = deltas[focus.sha]?.file {
                focus.files = [file]
            }
            matched = focus
            return await result + architecture(focus,names:names)
        }

        private struct Edit {
            let priority: Int
            let observed: String
            var context = ""
            var line: Int?
            var screen: String?
            var trail: [String] = []
            var action: String?

            var text: String {
                let phrase = action.map { " Action phrase: \($0)." } ?? ""
                return (screen.map { " Screen title: \($0)." + phrase } ?? "") + observed + context
            }
        }

        // Only admit short, literal headings in a fixed vocabulary. Never turn
        // arbitrary UI copy, a file name or a tooltip into model instructions.
        private static let labels = Set("""
            account accounts activity admin applications appointments availability billing booking bookings calendar
            catalog check checkout client clients contact contacts customer customers dashboard data details edit event events
            history home inventory invoice invoices list management manager members my new operations order orders overview
            payment payments people plan planning product products project projects queue report reports reservations review
            room rooms sales schedule service settings shipping staff status stock summary task tasks team teams ticket tickets
            time user users view weekly work workload worklist worklists
            """.split(whereSeparator:\.isWhitespace).map(String.init))

        private func heading(_ text: String) -> (title:String,trail:[String])? {
            let title = text.firstMatch(of:#/^<(?:\w*(?:Page|Screen|Shell|Layout|PageHeader))\s+title=["']([^"']{1,48})["']/#)?.1
                ?? text.firstMatch(of:#/^<h1(?:\s[^>]*)?>([^<]{1,48})<\/h1>/#)?.1
                ?? text.firstMatch(of:#/^\.navigationTitle\("([^"]{1,48})"\)/#)?.1
            func safe(_ label: String) -> Bool {
                let words = label.lowercased().split(separator:" ")
                return (1...4).contains(words.count) && words.allSatisfy { Self.labels.contains(String($0)) }
            }
            guard let title, safe(String(title)) else { return nil }
            var trail = [String]()
            if let path = text.firstMatch(of:#/\bcrumbs=\{\[([ '"a-zA-Z,]{1,140})\]\}/#)?.1 {
                let parts = path.split(separator:",").map { $0.trimmingCharacters(in:CharacterSet(charactersIn:" '\"")) }
                if (2...5).contains(parts.count), parts.last == String(title), parts.allSatisfy(safe) { trail = parts }
            }
            return (String(title),trail)
        }

        // One bounded read for both samples. Compare within a file and commit only.
        // Return fixed vocabulary, never patches, identifiers or displayed text.
        func editDetails(_ changes: [Change]) -> [String:(file:String?,detail:String,proof:ScreenChange?)] {
            let files = changes.flatMap { $0.files.prefix(2) } + changes.compactMap(\.responsePath)
            guard let output = git(changes[0].name,["show","--no-walk=unsorted","--format=%x00%H%x00","--root","-p",
                "--no-ext-diff","--no-textconv","--no-renames","--no-show-signature","--no-notes","--no-decorate",
                "--unified=999999","--no-color","--dst-prefix=b/"] + changes.map(\.sha) + ["--"] + files) else { return [:] }
            let sections = output.components(separatedBy:"\0")
            var result: [String:(file:String?,detail:String,proof:ScreenChange?)] = [:]
            for i in stride(from:1,to:sections.count - 1,by:2) {
                guard let change = changes.first(where:{ $0.sha == sections[i] }), active else { continue }
                var best: (path:String,edit:Edit)?, response = ""
                for patch in sections[i+1].components(separatedBy:"\ndiff --git ").dropFirst() {
                    let lines = patch.split(separator:"\n")
                    guard let header = lines.first(where:{ $0.hasPrefix("+++ b/") }) else { continue }
                    let path = String(header.dropFirst(6)), service = path == change.responsePath
                    guard service || change.files.prefix(2).contains(path),
                          let delta = lineChanges(lines.drop(while:{ !$0.hasPrefix("@@") }),service:service) else { continue }
                    if service { response = " Same edit in \(path).\(delta.text)" }
                    else if delta.priority > best?.edit.priority ?? -1 { best = (path,delta) }
                }
                if let best, let service = change.responsePath {
                    var selected = change
                    selected.files = [best.path]
                    if relatedRoutes([service],for:selected).isEmpty { response = "" }
                }
                var proof: ScreenChange?
                if let best, let title = best.edit.screen {
                    let location = best.edit.line.map { " · line \($0)" } ?? ""
                    proof = ScreenChange(screen:title,trail:best.edit.trail,
                        observed:best.edit.observed.trimmingCharacters(in:.whitespaces),
                        context:best.edit.context.trimmingCharacters(in:.whitespaces),
                        reference:"\(change.name) @ \(change.sha.prefix(8)) · \(best.path)" + location,action:best.edit.action)
                }
                result[change.sha] = (best?.path,(best?.edit.text ?? "") + response,proof)
            }
            return result
        }

        private static let fields: Set<String> = ["deadline","total","amount","date","time","status","price","name","address",
                                                   "capacity","quantity","balance","discount","owner","description","priority","availability"]

        // Prefer changes to data over a reused list, then fall back to the clearest screen detail.
        private func lineChanges(_ lines: ArraySlice<Substring>, service: Bool) -> Edit? {
            // A file can contain several screens whose functions reuse the same
            // variable names. Compare facts within a single component only.
            var component: [(Substring,Int)] = []
            var best: Edit?
            func finish() {
                if let edit = componentChange(component,service:service), edit.priority > best?.priority ?? -1 {
                    best = edit
                }
                component.removeAll(keepingCapacity:true)
            }
            var oldBlock = false, newBlock = false, lineNumber = 0
            let boundary = #/^\s*(?:export\s+)?(?:default\s+)?(?:async\s+)?(?:function\s+|class\s+|struct\s+|(?:const|let)\s+[A-Z]\w*\s*[^=]*=.*=>)/#
            for row in lines {
                guard active else { return nil }
                let added = row.first == "+", removed = row.first == "-"
                if added || row.first == " " { lineNumber += 1 }
                if row.utf8.contains(UInt8(ascii:"/")) || row.utf8.contains(UInt8(ascii:"-")) {
                    let ends = row.contains("*/") || row.contains("-->")
                    if ends || row.contains("/*") || row.contains("<!--") {
                        if !added { oldBlock = !ends }
                        if !removed { newBlock = !ends }
                        continue
                    }
                }
                guard (removed || !newBlock), (added || !oldBlock), row.utf8.count < 1500 else { continue }
                let text = row.dropFirst()
                if !service, text.hasPrefix("}") || text.prefixMatch(of:boundary) != nil {
                    finish()
                }
                component.append((row,lineNumber))
            }
            finish()
            return active ? best : nil
        }

        private func componentChange(_ rows: [(Substring,Int)], service: Bool) -> Edit? {
            var before = Set<String>(), after = Set<String>(), oldLists = Set<String>(), newLists = [String:Int]()
            var oldFields = Set<String>(), newFields = Set<String>()
            var context: [Substring:Set<String>] = [:]
            var label: (title:String,trail:[String])?, candidates = 0
            for (row,lineNumber) in rows {
                guard active else { return nil }
                let added = row.first == "+", removed = row.first == "-"
                if !removed, !service, candidates < 2, row.contains("<h1") || row.contains("title=") || row.contains(".navigationTitle(") {
                    let text = row.dropFirst().trimmingCharacters(in:.whitespaces)
                    if text.contains(#/^(?:<h1\b|<\w*(?:Page|Screen|Shell|Layout|PageHeader)\s+title=|\.navigationTitle\()/#) {
                        candidates += 1
                        label = candidates == 1 ? heading(text) : nil
                    }
                }
                if !added && !removed {
                    // Describe unchanged inputs separately. Never forward arbitrary identifiers.
                    guard !service, row.first == " ", row.contains("const "),
                          let read = row.firstMatch(of:#/^\s+const\s+\w+\s*=\s*(?:useMemo\(\(\)\s*=>\s*\(?)?(\w+)\??\.(\w+)\b/#)
                    else { continue }
                    switch read.2 {
                    case "by_team","per_team": context[read.1,default:[]].insert("figures by team")
                    case "by_person","per_person","by_user","by_owner": context[read.1,default:[]].insert("figures by person")
                    case "totals","availability","capacity","balance": context[read.1,default:[]].insert(String(read.2))
                    default: break
                    }
                    continue
                }
                let line = row.dropFirst().trimmingCharacters(in:.whitespaces)
                guard !line.hasPrefix("//"), !line.hasPrefix("/*"), !line.hasPrefix("*") else { continue }
                if service {
                    guard let object = line.wholeMatch(of:#/return\s+(?:ok|json|Response\.json|NextResponse\.json)\(\{([\w.,\s:]+)\}\);?/#) else { continue }
                    for part in object.1.split(separator:",") {
                        guard let field = part.wholeMatch(of:#/\s*(\w+)\s*(?::\s*[\w.]+\s*)?/#),
                              Self.fields.contains(String(field.1)) else { continue }
                        if row.first == "+" { newFields.insert(String(field.1)) } else { oldFields.insert(String(field.1)) }
                    }
                } else if let field = line.wholeMatch(of:#/(?:const|let|var)\s+\w+\s*=\s*(?:response|data|result)\??\.(\w+)\s*;?/#),
                          Self.fields.contains(String(field.1)) {
                    if row.first == "+" { newFields.insert(String(field.1)) } else { oldFields.insert(String(field.1)) }
                } else if line.hasPrefix("const "), line.contains("??") {
                    let compact = line.filter { !$0.isWhitespace }.trimmingCharacters(in:CharacterSet(charactersIn:";"))
                    if row.first == "-", let list = compact.wholeMatch(of:#/const(\w+)=(\w+)(\??\.\w+\?\?\[\])/#) {
                        oldLists.insert("const\(list.1)=useMemo(()=>\(list.2)\(list.3),[\(list.2)])")
                    } else if row.first == "+" { newLists[compact] = lineNumber }
                } else if let fact = observation(line) {
                    if row.first == "+" { after.insert(fact) } else { before.insert(fact) }
                }
            }
            if oldFields != newFields {
                let action = service ? "returns the " : "reads the "
                let removed = oldFields.subtracting(newFields).sorted().first.map { " Removed line: \(action)\($0)." } ?? ""
                let added = newFields.subtracting(oldFields).sorted().first.map { " Added line: \(action)\($0)." } ?? ""
                return Edit(priority:2,observed:removed + added,screen:label?.title,trail:label?.trail ?? [])
            }
            if let change = oldLists.intersection(newLists.keys).min(),
               let list = change.firstMatch(of:#/=>\s*(\w+)\??\.(\w+)\?\?/#) {
                let nouns: Set<Substring> = ["people","customers","accounts","orders","products","tickets","bookings",
                    "invoices","staff","teams","members","items","rooms","tasks","events","payments","records","users"]
                let subject = nouns.contains(list.2) ? " of \(list.2)" : ""
                let inputs = context[list.1]?.sorted().joined(separator:" and ")
                let prior = inputs.map { " The screen already used \($0) before this change." } ?? ""
                return Edit(priority:1,observed:" The screen reuses the existing list\(subject) while its input stays the same.",
                            context:prior,line:newLists[change],screen:label?.title,trail:label?.trail ?? [],
                            action:"reusing the existing list\(subject)")
            }
            guard before != after else { return nil }
            let removed = before.subtracting(after).sorted().prefix(2)
            let added = after.subtracting(before).sorted().prefix(2)
            var detail = ""
            if !removed.isEmpty { detail += " Removed lines: " + removed.joined(separator:", ") + "." }
            if !added.isEmpty { detail += " Added lines: " + added.joined(separator:", ") + "." }
            return Edit(priority:0,observed:detail,screen:label?.title,trail:label?.trail ?? [])
        }

        func observation(_ line: String) -> String? {
            guard line.utf8.contains(UInt8(ascii:"<")) else { return nil }
            if line.contains(#/<Suspense\s+fallback=\{null\}/#) { return "blank area while loading" }
            guard let tag = line.firstMatch(of:#/<(button|select|option|input|form|label|dialog|textarea|table|div|span|a|ul|li|nav|section)(?=[\s/>]|$)([^<>]*)/#) else { return nil }
            let control = ["button":"button","select":"selection menu","option":"choice","input":"entry field","form":"form",
                           "label":"label","dialog":"dialog","textarea":"text box","table":"table","nav":"navigation"][String(tag.1)]
            guard let role = tag.2.firstMatch(of:#/\srole=["'](button|listitem|list|tab|dialog|switch|checkbox|menu|alert|status|option|navigation|row|grid|link)["']/#) else { return control }
            let purpose = role.1 == "listitem" ? "list entry" : String(role.1)
            return "\(control ?? "group") marked as a \(purpose) for screen readers"
        }

        // Rank paths locally. Never turn a similar feature into an author or a meeting link.
        private func featureTerms(_ text: String) -> Set<String> {
            let common: Set<String> = [
                "update","change","changed","added","adding","should","could","would","there","their","about","using",
                "making","screen","frontend","backend","service","application","project","system","version","environment",
                "button","field","workflow","permission","customer","model","standard","component","logic","detail",
                "config","controller","helper","public","server","request","response","handler","create","design",
                "existing","admin","display","table","route","production","feature","manage","really","simple","after",
                "before","working","implement","support","index","state","widget","style","shared","module","interface"
            ]
            let split = text.replacingOccurrences(of:"([a-z])([A-Z])",with:"$1 $2",options:.regularExpression)
            return Set(terms(split).map { $0.hasSuffix("s") && !$0.hasSuffix("ss") ? String($0.dropLast()) : $0 })
                .filter { $0.count >= 5 && !common.contains($0) }
        }

        private mutating func matchingChange(in names: [String], features: Set<String>) async -> [(String,String)] {
            var matches: [(Change,Set<String>)] = []
            for name in names {
                guard let (history,withStatus) = pathInventory(name) else { return [] }
                for entry in history.split(separator:"\0") {
                    let lines = entry.split(separator:"\n")
                    guard let sha = lines.first, sha.wholeMatch(of:#/[a-f0-9]{40}/#) != nil else { return [] }
                    for item in lines.dropFirst() {
                        guard active else { return [] }
                        let path = String(item.dropFirst(withStatus ? 2 : 0))
                        guard path.utf8.count <= 170 else { continue }
                        let lower = path.lowercased()
                        guard features.lazy.filter({ lower.contains($0) }).prefix(2).count == 2,
                              safePath(path), !lower.hasPrefix("vendor/"), !lower.contains("node_modules/"),
                              lower.contains(#/\.(?:tsx?|jsx?|vue|svelte|css|html|swift|py|go|rb|php|java|kt|cs|dart|rs)$/#) else { continue }
                        let overlap = featureTerms(path).intersection(features)
                        guard overlap.count >= 2, overlap.count >= (matches.first?.1.count ?? 0) else { continue }
                        if overlap.count > (matches.first?.1.count ?? 0) { matches = [] }
                        if matches.last?.0.name != name {
                            matches.append((Change(name:name,author:"",date:"",sha:String(sha),files:[path]),overlap))
                        }
                    }
                }
            }
            guard active, matches.count == 1, let (hit,terms) = matches.first else {
                limitation = matches.isEmpty ? "No distinctive change found in recent Git history." :
                    "Several repositories contain similar changes. Choose a project to narrow the search."
                return []
            }
            limitation = nil
            matched = hit
            let reason = "Possible project match for " + terms.sorted().joined(separator:", ") + ". Changed " +
                hit.files[0] + ". Speaker, exact change and delivery unverified."
            return await [("Git \(hit.name) @ \(hit.sha.prefix(8))",reason)] + architecture(hit,names:[hit.name])
        }

        // A commit on a side branch can be a tiny fix in a much larger change.
        // Confirm actual membership, not just a newer merge with a similar name.
        func enclosingMerge(_ change: Change, head: String) -> String? {
            guard change.sha != head,
                  let ancestry = git(change.name,["rev-list","--merges","-256","--ancestry-path",change.sha+".."+head,"--"]),
                  !ancestry.isEmpty,
                  let main = git(change.name,["rev-list","--first-parent","--merges","-128",head,"--"]) else { return nil }
            let ancestors = Set(ancestry.split(separator:"\n"))
            guard let merge = main.split(separator:"\n").last(where:ancestors.contains).map(String.init),
                  merge.wholeMatch(of:#/[0-9a-f]{40}/#) != nil,
                  let side = git(change.name,["rev-list","-512",merge+"^1.."+merge,"--"]),
                  side.split(separator:"\n").contains(Substring(change.sha)) else { return nil }
            return merge
        }

        func relatedRoutes(_ paths: Set<String>, for change: Change) -> [String] {
            paths.filter { path in
                guard active, path.contains(#/(?:/api/.*?/route\.[jt]s|/(?:views|routes|controllers|handlers)[^/]*\.(?:py|rb|go|ts|js|php))$/#),
                      safePath(path) else { return false }
                let components = path.split(separator:"/")
                for file in change.files.prefix(3) {
                    let source = file.split(separator:"/")
                    let shared = zip(components,source).prefix(while:{ $0 == $1 }).count
                    let left = featureTerms(source.dropFirst(shared).joined(separator:"/"))
                    let right = featureTerms(components.dropFirst(shared).joined(separator:"/"))
                    if !left.isDisjoint(with:right) { return true }
                }
                return false
            }.sorted()
        }

        func trace(_ change: Change, head: String, names: [String], catalog: [String], paths: [String]?) -> [(String,String)] {
            let repo = change.name
            let allowed = trusted(names,catalog:catalog,families:[])
            guard allowed.contains(repo), revision(repo) == head else { return [] }
            var candidates = relatedRoutes(change.added,for:change)
            // A read actually used by the edited screen outranks a neighboring feature in a merge.
            if candidates.isEmpty, change.files.prefix(2).contains(where:{ $0.hasSuffix(".tsx") }),
               let files = paths ?? tree(repo,change.sha,screenTrace:true) {
                for path in change.files.prefix(2) {
                    let fact = ScreenDataTrace.follow(path,files:files) { file in
                        guard active, safePath(file) else { return nil }
                        return git(repo,["cat-file","blob",change.sha + ":" + file])
                    }
                    if let fact, active, revision(repo) == head {
                        return [("Screen data \(repo) @ \(change.sha.prefix(8))",fact)]
                    }
                }
            }
            let merge = candidates.isEmpty ? enclosingMerge(change,head:head) : nil
            let ref = merge ?? change.sha
            if candidates.isEmpty {
                guard let files = git(repo,["diff-tree","--root","-r","--no-commit-id","--no-renames","--no-ext-diff",
                                            "--no-textconv","--name-only","--diff-filter=A"] +
                                      (merge == nil ? [ref] : [ref+"^1",ref]) + ["--"]) else { return [] }
                candidates = relatedRoutes(Set(files.split(separator:"\n").map(String.init)),for:change)
            }
            let description = merge == nil ? "Same commit" : "Wider merge containing the matched edit, individual authorship unknown"
            var best: (path:String, fact:String, score:Int)?
            for path in candidates.prefix(5) {
                guard let raw = git(repo,["cat-file","blob",ref+":"+path]) else { continue }
                let code = ScreenDataTrace.codeOnly(raw)
                let methods = Set(code.matches(of:#/(?:function\s+|def\s+|@router\.)(?i:(get|put|post|patch|delete))\s*\(/#).map { $0.1.uppercased() })
                guard !methods.isEmpty else { continue }
                let header = raw.prefix(1200).lowercased()
                let notes = header.split(whereSeparator:{ ".!?\n".contains($0) }).filter {
                    !$0.contains(#/\b(?:no|not|never|without|replaces?|replaced|formerly|previously|removed|instead|unlike|obsolete|deprecated)\b/#)
                }
                let temporary = notes.contains { $0.contains(#/\b(?:in[- ]memory|memory only|own memory|reset demo|temporary storage)\b/#) }
                let demo = notes.contains { $0.contains(#/\b(?:proto-fake|prototype|fake routes?)\b/#) }
                let mockData = notes.contains { $0.contains(#/\b(?:mock data|fixture data|mock responses?)\b/#) }
                let supported: Set<String> = ["save","create","update","move","change","transfer","undo","cancel","approve","reject","delete","reset","assign","send","archive","restore","submit","publish","edit","skip","merge","reassign","schedule","withdraw","refund","return","reopen"]
                let qualifiers = Set(["admin","manager","owner","supervisor","user","agent","guest","staff","team"])
                    .union(path.lowercased().split(whereSeparator:{ !$0.isLetter }).map(String.init))
                let actions = Set(code.matches(of:#/\bcase\s+['"]([a-z]+(?:[_-][a-z]+)*)['"]\s*:/#).compactMap { match -> String? in
                    let words = match.1.split(whereSeparator:{ $0 == "_" || $0 == "-" }).map(String.init)
                    guard words.contains(where:supported.contains),
                          words.allSatisfy({ supported.contains($0) || qualifiers.contains($0) }) else { return nil }
                    return words.joined(separator:" ")
                }).sorted().prefix(6)
                var fact = "\(description). Added \(path) with \(methods.sorted().joined(separator:", "))."
                if !actions.isEmpty { fact += " Action branches include \(actions.joined(separator:", "))." }
                if demo { fact += " Header mentions a prototype or fake route." }
                if mockData { fact += " Header mentions mock data." }
                if temporary { fact += " Header mentions in memory storage." }
                if code.contains(#/\b(?:isSupervisor|isAdmin|hasPermission|requirePermission|permission_required|authorize)\b/#) {
                    fact += " Contains a role or permission reference."
                }
                let score = actions.count
                if score > best?.score ?? -1 { best = (path,fact,score) }
            }
            guard let best, active else { return [] }
            var facts = [("Change \(repo) @ \(ref.prefix(8))",best.fact + " Runtime unverified.")]
            if let range = best.path.range(of:"/api/"), let family = MeetingContext.key(for:repo) {
                let suffix = String(best.path[range.lowerBound...])
                for peer in allowed where peer != repo && MeetingContext.key(for:peer) == family {
                    guard let sha = revision(peer), let paths = tree(peer,sha,matching:["/api/"]),
                          paths.contains(where:{ $0.contains("/api/") && $0.hasSuffix("/route.ts") }) else { continue }
                    let exact = paths.contains(where:{ $0.hasSuffix(suffix) })
                    let result = exact ? "exact route file found" : "no exact route file found"
                    facts.append(("Comparison \(peer) @ \(sha.prefix(8))",
                                  "\(suffix): \(result) in this snapshot. Other implementations, behavior and deployment unknown."))
                    if facts.count == 3 { break }
                }
            }
            return active && revision(repo) == head ? facts : []
        }

        mutating func architecture(_ first: Change, names: [String]) async -> [(String,String)] {
            var result: [(String,String)] = []
            let trace = live && first.files.prefix(2).contains { $0.hasSuffix(".tsx") }
            guard let files = tree(first.name,first.sha,screenTrace:trace) else { return result }
            if trace { tracePaths = files }
            let source = "\(first.name) @ \(first.sha.prefix(8))"
            if let api = apiEvidence(first,tree:files) { result.append(("API \(source)",api)) }
            let workflows = files.filter { $0.hasPrefix(".github/workflows/") && $0.contains(#/(?i)(?:check|ci|build|deploy)[^/]*\.ya?ml$/#) }
            if let check = workflows.first(where:{ !$0.contains("deploy") }) {
                let content = git(first.name,["cat-file","blob",first.sha + ":" + check]) ?? ""
                let commands = ["npm run check","npm run build","npm test","npm run test"].filter { content.contains("run: " + $0) }
                let paths = ([check] + workflows.filter { $0.contains("deploy") }.prefix(1)).joined(separator:", ")
                let detail = commands.isEmpty ? "" : " Defines " + commands.joined(separator:", ") + "."
                result.append(("Workflows \(source)","\(paths).\(detail) Runs and deployment unverified."))
            }
            let topics = Set(first.files.prefix(3).flatMap { terms($0) })
            guard let key = MeetingContext.key(for:first.name), !topics.isEmpty else { return result }
            var peers = names.filter { $0 != first.name && MeetingContext.key(for:$0) == key }[...]
            // Never read more peers than remaining evidence slots. Completion
            // order must not change the citations sent to the model.
            let scan = self
            while active, !peers.isEmpty, result.count < 6 {
                let batch = peers.prefix(min(3,6 - result.count))
                let facts = await withTaskGroup(of:(String,(String,String)?).self) { group in
                    for peer in batch {
                        group.addTask { (peer,scan.relatedEvidence(peer,topics:topics)) }
                    }
                    var found = [String:(String,String)]()
                    for await (peer,fact) in group { found[peer] = fact }
                    return found
                }
                result += batch.compactMap { facts[$0] }
                peers = peers.dropFirst(batch.count)
            }
            return result
        }

        mutating func apiEvidence(_ change: Change, tree: [String]) -> String? {
            for path in change.files.prefix(2) {
                guard let component = git(change.name,["cat-file","blob",change.sha + ":" + path]),
                      let link = ScreenDataTrace.codeOnly(component).firstMatch(of:#/from\s*['"]@/([a-zA-Z0-9_/-]*api/[a-zA-Z0-9_/-]+)['"]/#) else { continue }
                let suffix = "/" + link.1 + ".ts"
                let clients = tree.filter { $0.hasSuffix(suffix) || $0 == suffix.dropFirst() }
                guard clients.count == 1, let client = clients.first,
                      let text = git(change.name,["cat-file","blob",change.sha + ":" + client]) else { continue }
                let banner = text.prefix(1200).lowercased().replacingOccurrences(of:#"[\s*]+"#,with:" ",options:.regularExpression)
                // Retired or explicitly contradicted controls are not demonstrations.
                let header = banner.contains(#/\b(?:removed|deprecated|formerly|disabled|obsolete|no|replaced|retired|never|without|not (?:a|in|using|used|simulate|simulated|simulating|support|have))\b/#) ? "" : banner
                var facts = [(live ? "Snapshot only. " : "") + "UI references \(client)"]
                if header.contains(#/\bprototype\b/#) { facts.append("prototype") }
                if header.contains(#/\b(?:prototype fakes?|fake routes?)\b/#) { facts.append("fake routes") }
                if header.contains(#/\b(?:mock (?:responses?|data)|fixture data)\b/#) { facts.append("fake or mock API data") }
                if header.contains("viewing as") && header.contains("role") {
                    let control = live && header.contains(#/["']viewing as["'] switch/#) ? #" with the "Viewing as" switch"# : ""
                    facts.append("simulated role selection" + control)
                    if !control.isEmpty { controlSource = "API \(change.name) @ \(change.sha.prefix(8))" }
                }
                if header.contains("signed-in") && header.contains("permissions") {
                    facts.append(header.contains("real app uses") ? "real app uses signed-in permissions" : "signed-in permissions")
                }
                return facts[0] + "." + (facts.count > 1 ? " Header mentions " + facts.dropFirst().joined(separator:", ") + ". Runtime unverified." : "")
            }
            return nil
        }

        func terms(_ path: String) -> [String] {
            let generic = ["prototype","components","component","features","dashboard","pages","index","layout","client","overlay","build","redesign","styles","tests","views","common"]
            return path.lowercased().split { !$0.isLetter }.compactMap { word in
                guard word.count >= 5, !generic.contains(String(word)) else { return nil }
                return String(word)
            }
        }

        func relatedEvidence(_ name: String, topics: Set<String>) -> (String,String)? {
            let related = topics.union(topics.map { $0.hasSuffix("s") ? String($0.dropLast()) : $0 + "s" })
            guard let sha = revision(name),
                  let files = tree(name,sha,matching:related) else { return nil }
            let relevant = files.compactMap { path -> (String, Int)? in
                let words = terms(path)
                guard !related.isDisjoint(with:words) else { return nil }
                return (path, topics.isDisjoint(with:words) ? 1 : 0)
            }.sorted { ($0.1,$0.0.count) < ($1.1,$1.0.count) }.map(\.0)
            guard let endpoint = relevant.first(where:{ !$0.contains("test") && $0.contains(#/(/api/.*/route\.|/views[^/]*\.py$)/#) }) else { return nil }
            var evidence = [endpoint]
            if let test = relevant.first(where:{ $0.contains("test") }) { evidence.append(test) }
            evidence += files.filter { $0.contains(#/^\.github/workflows/(ci|deploy[^/]*)\.ya?ml$/#) }.prefix(2)
            let source = git(name,["cat-file","blob",sha + ":" + endpoint]) ?? ""
            let header = String(source.prefix(800))
            var detail = ""
            if let route = header.firstMatch(of:#/\b(GET|POST|PUT|PATCH|DELETE) (\/api\/[a-zA-Z_-]{2,40}\/)/#) {
                detail += " Header mentions \(route.0)."
            } else if let method = header.firstMatch(of:#/export (?:async )?function (GET|POST|PUT|PATCH|DELETE)\(/#),
                      let path = header.firstMatch(of:#/path:\s*[\x60'"](\/api\/[a-zA-Z_-]{2,40}\/)/#) {
                detail += " \(method.1) \(path.1)."
            }
            if header.localizedCaseInsensitiveContains("dropdown") { detail += " Header describes a dropdown." }
            if header.localizedCaseInsensitiveContains("read-only") { detail += " Header says read-only." }
            return ("Related \(name) @ \(sha.prefix(8))","Existing paths: \(evidence.joined(separator:", ")).\(detail) Similar names only. Feature parity and runs unknown.")
        }

        func tree(_ name: String, _ sha: String, matching: Set<String>? = nil, screenTrace: Bool = false) -> [String]? {
            git(name,["ls-tree","-r","--format=%(objectmode)%x09%(path)",sha,"--"])?.split(separator:"\n").compactMap {
                guard $0.hasPrefix("100644\t") || $0.hasPrefix("100755\t") else { return nil }
                let path = String($0.dropFirst(7))
                // Only these entries can supply a workflow, API import, endpoint or test.
                if !path.hasPrefix(".github/workflows/") {
                    if let matching {
                        guard path.contains("/api/") || path.contains("views") || path.contains("test") else { return nil }
                        let lower = path.lowercased()
                        guard matching.contains(where:lower.contains) else { return nil }
                    } else if !(screenTrace && path.hasSuffix("/BACKEND.md")) {
                        guard path.hasSuffix(".ts"), path.contains("api/") || (screenTrace && path.contains("server/")) else { return nil }
                    }
                }
                return safePath(path) ? path : nil
            }
        }

        func safePath(_ path: String) -> Bool {
            path.utf8.count <= 170 && path.wholeMatch(of:#/[a-zA-Z0-9._/()\[\]-]+/#) != nil &&
            !path.contains(#/(?i)\.\.|secret|password|credential|\.env|api[_-]?key|token|private|bearer|gh[pousr]_|sk-|[a-z0-9_-]{40,}/#)
        }

        func safeRepository(_ name: String) -> Bool {
            let dir = root.appendingPathComponent(name).appendingPathComponent(".git")
            for part in ["","objects","objects/info","objects/pack","refs","refs/remotes","refs/remotes/origin"] {
                let fd = open(dir.appendingPathComponent(part).path,O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
                guard fd >= 0 else { return false }
                close(fd)
            }
            var info = stat()
            for part in ["commondir","objects/info/alternates","objects/info/http-alternates","config.worktree"] {
                guard lstat(dir.appendingPathComponent(part).path,&info) != 0, errno == ENOENT else { return false }
            }
            func metadata(_ path: String, limit: Int) -> String? {
                let fd = open(dir.appendingPathComponent(path).path,O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC)
                guard fd >= 0 else { return nil }
                defer { close(fd) }
                guard fstat(fd,&info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
                      info.st_size <= limit, let data = try? FileHandle(fileDescriptor:fd,closeOnDealloc:false).read(upToCount:limit)
                else { return nil }
                return String(data:data,encoding:.utf8)?.trimmingCharacters(in:.whitespacesAndNewlines)
            }
            guard let config = metadata("config",limit:128_000),
                  !config.contains(#/(?im)\[\s*include|^\s*worktree\s*=/#),
                  let head = metadata("refs/remotes/origin/HEAD",limit:256),
                  let branch = head.wholeMatch(of:#/ref: (refs/remotes/origin/[A-Za-z0-9][A-Za-z0-9._-]*)/#)
            else { return false }
            for part in ["HEAD","packed-refs",String(branch.1)] {
                if lstat(dir.appendingPathComponent(part).path,&info) == 0, info.st_mode & S_IFMT != S_IFREG { return false }
            }
            if let sha = metadata(String(branch.1),limit:128), sha.wholeMatch(of:#/[a-f0-9]{40}/#) == nil { return false }
            return true
        }

        // Read only committed objects. No checkout, shell, credential helpers, hooks, external diff or lazy fetch.
        func git(_ name: String, _ arguments: [String]) -> String? {
            guard active else { return nil }
            let process = Process(), output = Pipe()
            process.executableURL = executable
            process.currentDirectoryURL = root
            process.environment = ["PATH":"/usr/bin:/bin","GIT_CONFIG_NOSYSTEM":"1","GIT_CONFIG_GLOBAL":"/dev/null",
                "GIT_ALLOW_PROTOCOL":"","GIT_TERMINAL_PROMPT":"0","GIT_ATTR_NOSYSTEM":"1"]
            process.arguments = ["--no-pager","--no-lazy-fetch","--no-replace-objects","--no-optional-locks",
                "--git-dir=\(name)/.git","-c","core.hooksPath=/dev/null","-c","core.fsmonitor=false",
                "-c","credential.helper=","-c","protocol.allow=never"] + arguments
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            // Foundation's waitUntilExit can poll the run loop for each short Git command.
            let finished = DispatchSemaphore(value:0)
            process.terminationHandler = { _ in finished.signal() }
            do { try process.run() } catch { return nil }
            let timeout = DispatchWorkItem { if process.isRunning { process.terminate() } }
            DispatchQueue.global().asyncAfter(deadline:deadline,execute:timeout)
            defer {
                timeout.cancel()
                if process.isRunning { process.terminate() }
            }
            var data = Data()
            while let bytes = try? output.fileHandleForReading.read(upToCount:16384), !bytes.isEmpty {
                guard active, data.count + bytes.count <= 384_000 else { return nil }
                data.append(bytes)
            }
            guard finished.wait(timeout:deadline) == .success, process.terminationStatus == 0, active else { return nil }
            return String(data:data,encoding:.utf8)
        }
    }
}
