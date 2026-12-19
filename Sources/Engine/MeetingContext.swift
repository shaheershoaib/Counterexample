import Darwin
import Foundation

public enum MeetingContext {
    private static let generic: Set<String> = [
        "app", "apps", "api", "backend", "build", "call", "client", "customer", "demo", "design", "dev",
        "development", "discovery", "docs", "eng", "frontend", "internal", "meeting", "mobile", "monthly",
        "notes", "platform", "portal", "product", "project", "projects", "prototype", "review", "sales",
        "service", "services", "software", "studio", "support", "sync", "team", "test", "update", "web", "weekly"
    ]

    private static func words(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    public static func match(_ title: String, projects: [String]) -> String? {
        let terms = Set(words(title))
        var candidates: [(name: String, key: String, score: Int)] = []
        for project in projects {
            let parts = words(project)
            guard let key = parts.first(where: { $0.count >= 3 && !generic.contains($0) && $0.contains(where: \.isLetter) }),
                  terms.contains(key) else { continue }
            candidates.append((project, key, terms.intersection(parts).count))
        }
        // Additional words can distinguish two workspaces for one client, never two clients.
        guard Set(candidates.map(\.key)).count == 1, let best = candidates.map(\.score).max() else { return nil }
        let winners = candidates.filter { $0.score == best }
        return winners.count == 1 ? winners.first?.name : nil
    }

    // Only an exact selection may link two meetings. A client stem alone is insufficient.
    public static func scope(_ project: String?, projects: [String], repositories: [String]) -> String? {
        guard let name = project?.lowercased(), !name.isEmpty,
              projects.filter({ $0.lowercased() == name }).count == 1 else { return nil }
        let matches = Set(repositories.map { $0.lowercased() }.filter { $0.split(separator:"/").last.map(String.init) == name })
        guard matches.count <= 1 else { return nil }
        return matches.first.map { "github:" + $0 } ?? "local:" + name
    }

    public static func prior(_ notes: [(String, Date, String)], project: String, projects: [String], before: Date) -> [(String, String)] {
        let past = notes.filter { $0.1 < before }.sorted { $0.1 > $1.1 }
        var result: [(String, String)] = []
        for (title, date, note) in past.prefix(100) {
            guard match(title, projects: projects) == project, let content = excerpt(note) else { continue }
            let day = date.formatted(.iso8601.year().month().day())
            result.append(("\(day) \(title.prefix(100))", content))
            if result.count == 4 { break }
        }
        return result
    }

    private static func children(_ folder: URL) -> [URL] {
        guard let flags = try? folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              flags.isDirectory == true, flags.isSymbolicLink == false,
              let listing = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isSymbolicLinkKey, .isDirectoryKey],
                                                          options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]) else { return [] }
        let items = Array(listing.prefix(513))
        // Avoid selecting a unique-looking project from an incomplete catalog.
        guard items.count <= 512 else { return [] }
        return (items as? [URL]) ?? []
    }

    public static func projects(root: URL) -> [String] {
        children(root).compactMap { url in
            let name = url.lastPathComponent
            guard !name.lowercased().hasSuffix("-worktrees"), name != "node_modules",
                  name.rangeOfCharacter(from: .controlCharacters) == nil,
                  let flags = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                  flags.isDirectory == true, flags.isSymbolicLink == false else { return nil }
            return name
        }.sorted()
    }

    public static func documents(project: String, root: URL) -> [(String, String)] {
        guard projects(root: root).contains(project) else { return [] }
        let folder = root.resolvingSymlinksInPath().appendingPathComponent(project)
        let rootDocs = children(folder).filter { ["readme.md", "product.md", "design.md"].contains($0.lastPathComponent.lowercased()) }
        let excluded: Set<String> = ["agents", "claude", "secret", "secrets", "password", "passwords", "credentials", "env", "tokens", "keys", "private"]
        let docs = children(folder.appendingPathComponent("docs")).filter {
            $0.pathExtension.lowercased() == "md" && excluded.isDisjoint(with: words($0.lastPathComponent))
        }
        var results: [(String, String)] = []
        for url in (rootDocs.sorted { $0.path < $1.path } + docs.sorted { $0.path < $1.path }).prefix(12) {
            guard let raw = read(url), let content = excerpt(raw) else { continue }
            let path = url.path.dropFirst(folder.path.count + 1)
            results.append(("\(project)/\(path)", content))
            if results.count == 6 { break }
        }
        return results
    }

    public static func identifiers(in title: String, projects: [String]) -> Set<String> {
        Set(words(title)).intersection(projects.compactMap(key))
    }

    public static func key(for name: String) -> String? {
        words(name).first { $0.count >= 3 && !generic.contains($0) && $0.contains(where: \.isLetter) }
    }

    public static func repositories(_ projects: [String], root: URL) -> [String] {
        let known = Set(self.projects(root:root))
        return projects.prefix(4).compactMap { project in
            known.contains(project) ? repository(in:root.appendingPathComponent(project)) : nil
        }
    }

    static func repository(in folder: URL) -> String? {
        guard let config = read(folder.appendingPathComponent(".git/config")) else { return nil }
        var origin = false
        for line in config.components(separatedBy:.newlines) {
            let value = line.trimmingCharacters(in:.whitespaces)
            if value.hasPrefix("[") { origin = value == "[remote \"origin\"]" }
            guard origin, let capture = value.wholeMatch(of: #/^url\s*=\s*(?:https://github\.com/|git@github\.com:)([A-Za-z0-9_-]+/[A-Za-z0-9_][A-Za-z0-9_.-]+)$/#) else { continue }
            let repo = String(capture.1)
            return repo.hasSuffix(".git") ? String(repo.dropLast(4)) : repo
        }
        return nil
    }

    private static func read(_ url: URL) -> String? {
        // Reject symlinks anywhere in the path at open time, including swapped parent folders.
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW_ANY | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
              info.st_size > 0, info.st_size <= 128_000,
              let data = try? FileHandle(fileDescriptor: fd, closeOnDealloc: false).read(upToCount: 128_000),
              let text = String(data: data, encoding: .utf8), !text.utf8.contains(0) else { return nil }
        return text
    }

    public static func agenda(_ event: Appointment) -> String {
        [event.title,excerpt(event.notes)].compactMap { $0 }.joined(separator:"\n")
    }

    public static func excerpt(_ text: String) -> String? {
        let lines = text.prefix(32_000).split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).prefix(600)
        // Preserve line numbers even when removing a whole block of sensitive text.
        var endMarker: String?
        let result = lines.map { line -> String in
            if endMarker == nil {
                if line.contains("-----BEGIN ") { endMarker = "-----END " }
                else if line.contains("<!--") { endMarker = "-->" }
            }
            if let marker = endMarker {
                if line.contains(marker) { endMarker = nil }
                return ""
            }
            return line.range(of: #"(?i)(password|secret|credential|api[_ -]?key|token|private key|bearer |https?://|[a-z0-9_+-]{40,})"#,
                              options: .regularExpression) == nil ? String(line) : ""
        }.joined(separator: "\n")
        return result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : result
    }
}
