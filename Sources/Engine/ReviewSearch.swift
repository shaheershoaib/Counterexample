import Foundation

/// The provider can ask for keywords. No path, URL, command or connector is available here.
public enum ReviewSearch {
    public enum Mode: String, CaseIterable {
        case automatic = "Automatic", preview = "Preview first", off = "Off"
    }
    public static let offer = """
    If a project fact could change the recommendation, request a local search instead of answering. Reply only with LOOKUP followed by up to five specific keywords separated by spaces. Otherwise answer now.

    """ + "\n"

    public static func query(_ reply: String) throws -> String? {
        guard reply.hasPrefix("LOOKUP") else { return nil }
        guard reply.utf8.count <= 170,
              reply.wholeMatch(of:#/LOOKUP(?: [A-Za-z][A-Za-z0-9_-]{1,30}){1,5}/#) != nil else {
            throw ModelReview.Failure.invalid
        }
        return String(reply.dropFirst(7))
    }

    public static func find(_ query: String, in documents: [(String,String)]) async throws -> String {
        let words = Set(query.lowercased().split(separator:" ").map(String.init))
        let sensitive = #/(?i)sk-|gh[pousr]_|github_pat_|xox[baprs]-|AKIA|authorization|-----|[\w.+-]+@[\w.-]+|[a-z0-9+/=_-]{28,}/#
        var hits: [(score:Int,line:String)] = []
        var scanned = 0
        for (title,body) in documents.prefix(28) {
            try Task.checkCancellation()
            guard !title.contains(where:\.isNewline), !title.contains(sensitive),
                  let label = MeetingContext.excerpt(String(title.prefix(96))),
                  let text = MeetingContext.excerpt(String(body.prefix(12000))) else { continue }
            scanned += 1
            for (i,line) in text.components(separatedBy:"\n").enumerated() {
                let excerpt = String(line.prefix(280))
                let lower = excerpt.lowercased()
                let score = words.filter { lower.contains($0) }.count
                guard score > 0, !line.contains(sensitive) else { continue }
                let hit = "[\(label):\(i+1)] \(excerpt)"
                let slot = hits.firstIndex { $0.score < score } ?? hits.count
                if slot < 3 {
                    hits.insert((score,hit),at:slot)
                    if hits.count > 3 { hits.removeLast() }
                }
            }
        }
        let result = hits.isEmpty ? "No matching lines. Identify the missing evidence." : hits.map(\.line).joined(separator:"\n")
        return """
        Search for "\(query)" across bounded excerpts of \(scanned) loaded sources.
        \(result)
        """
    }
}
