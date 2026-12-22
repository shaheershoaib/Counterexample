import CryptoKit
import Foundation
import LocalAuthentication
import Security

public enum Speaker: String, Codable {
    case you = "You", others = "Others", room = "Room", typed = "Typed", replay = "Replay"
}

public struct Turn: Codable, Equatable, Identifiable {
    public let id: UUID
    public let text: String
    public let speaker: Speaker
    public var voice: Int?
    public init(_ text: String, speaker: Speaker, voice: Int? = nil) {
        id = UUID()
        self.text = text
        self.speaker = speaker
        self.voice = voice
    }

    public var introducedName: String? {
        guard speaker == .others || speaker == .room,
              let match = text.firstMatch(of: #/^(?:(?:Hi|Hey|Hello)[, !]+)?(?:I'm|I’m|I am|[Mm]y name is|[Tt]his is) ([A-Z][a-zA-Z'-]{1,30})(?=[.,!]| from | here\b|$)/#)
        else { return nil }
        return String(match.1)
    }

    public func label(_ names: [Int:String]) -> String {
        guard let voice else { return speaker.rawValue }
        return names[voice] ?? "Speaker \(voice)"
    }
}

public struct Citation: Codable, Equatable {
    private let meetingID: UUID?
    private let turnID: UUID?
    private let scope: String?
    private let source: String
    private let line: Int
    private let excerpt: String

    init(_ hit: Passage, scope: String?) {
        self.scope = scope
        meetingID = hit.meetingID
        turnID = hit.turnID
        line = hit.line
        // Never duplicate another meeting's text or speaker in the archive.
        source = meetingID == nil ? String(hit.source.prefix(180)) : ""
        excerpt = meetingID == nil ? MeetingContext.excerpt(String(hit.text.prefix(500))) ?? "" : ""
    }

    public func resolve(in records: [Conversation], scope: String?) -> Passage? {
        guard self.scope == scope else { return nil }
        guard let meetingID else {
            return excerpt.isEmpty ? nil : Passage(source:source,line:line,text:excerpt)
        }
        guard let scope, let event = records.first(where:{ $0.id == meetingID && $0.project == scope }),
              let index = event.turns.firstIndex(where:{ $0.id == turnID }) else { return nil }
        let turn = event.turns[index]
        let day = event.started.formatted(date:.abbreviated,time:.omitted)
        return Passage(source:"\(day) · \(event.title) · \(turn.label(event.names))",
                       line:index+1,text:turn.text,meetingID:meetingID,turnID:turn.id)
    }
}

public struct Challenge: Codable, Identifiable, Equatable {
    public let id: UUID
    public let kind: String
    public let question: String
    public let assumption: String
    public var citations: [Citation]

    public init(turn: Turn, cue: Cue, scope: String?) {
        id = turn.id
        kind = cue.kind
        question = cue.question
        assumption = cue.assumption
        citations = cue.hits.prefix(3).map { Citation($0,scope:scope) }
    }
}

public struct Conversation: Codable, Identifiable, Equatable {
    public var id = UUID()
    public var started = Date()
    public var updated = Date()
    public var title = "Untitled meeting"
    public var project: String?
    public var turns: [Turn] = []
    public var names: [Int:String] = [:]
    public var challenges: [Challenge]?
    public var questions: [String] = []
    public var saved: [String] = []
    public init() {}

    public var projectLabel: String? {
        project.map { String($0.split(separator:":",maxSplits:1).last ?? "") }
    }

    public var voices: [Int] { Set(turns.compactMap(\.voice)).union(names.keys).sorted() }

    public mutating func capture(_ cue: Cue, at turn: Turn) {
        let value = Challenge(turn:turn,cue:cue,scope:project)
        if let i = challenges?.firstIndex(where:{ $0.id == turn.id }) {
            // A background source lookup may enrich a suggestion after it appears.
            if !value.citations.isEmpty { challenges?[i] = value }
        } else {
            if challenges == nil { challenges = [] }
            challenges?.append(value)
        }
    }

    public func matches(_ term: String) -> Bool {
        func found(_ s: String) -> Bool { s.localizedCaseInsensitiveContains(term) }
        return term.isEmpty || found(title) || found(project ?? "") || questions.contains(where:found)
            || challenges?.contains { found($0.kind) || found($0.assumption) } == true
            || saved.contains(where:found) || turns.contains { found($0.text) || found($0.label(names)) }
    }
}

// Store one authenticated, atomic snapshot per meeting. No audio or source documents.
public final class HistoryStore {
    private let directory: URL
    private var key: SymmetricKey?
    private let files = FileManager.default
    public private(set) var unreadable = 0
    public enum Failure: Error { case locked, cancelled, missingKey, keychain, invalidFile }
    var readKey: ([String:Any]) -> (OSStatus,Data?) = { query in
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary,&item)
        return (status,item as? Data)
    }
    var addKey: ([String:Any]) -> OSStatus = { SecItemAdd($0 as CFDictionary,nil) }

    public init(directory: URL, key: SymmetricKey? = nil) {
        self.directory = directory
        self.key = key
    }

    public static func local() -> HistoryStore {
        HistoryStore(directory:URL.applicationSupportDirectory.appending(path:"Counterexample/History"))
    }

    // Only an explicit unlock may prompt or create the initial key. A save never
    // initiates Keychain access, including after a declined or cancelled unlock.
    public func unlock(interactive: Bool) throws -> [Conversation] {
        if key != nil { return try load() }
        let entries = try listing()
        var query: [String:Any] = [
            kSecClass as String:kSecClassGenericPassword,
            kSecAttrService as String:"local.counterexample.meetings.history",
            kSecAttrAccount as String:"archive-v1",
        ]
        var request = query
        request[kSecReturnData as String] = true
        if !interactive {
            let context = LAContext()
            context.interactionNotAllowed = true
            request[kSecUseAuthenticationContext as String] = context
        }
        let (status,data) = readKey(request)
        switch status {
        case errSecSuccess:
            guard let data, data.count == 32 else { throw Failure.keychain }
            key = SymmetricKey(data:data)
        case errSecItemNotFound:
            guard entries.isEmpty else { throw Failure.missingKey }
            guard interactive else { throw Failure.locked }
            let result = SymmetricKey(size:.bits256)
            query[kSecValueData as String] = result.withUnsafeBytes { Data($0) }
            query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            guard try listing().isEmpty, addKey(query) == errSecSuccess else { throw Failure.keychain }
            key = result
        case errSecUserCanceled: throw Failure.cancelled
        case errSecInteractionNotAllowed,errSecAuthFailed: throw Failure.locked
        default: throw Failure.keychain
        }
        do { return try load() }
        catch { key = nil; throw error }
    }

    private func url(_ id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString).appendingPathExtension("meeting")
    }

    private func listing() throws -> [URL] {
        try files.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        guard directory.resolvingSymlinksInPath().standardizedFileURL.path == directory.standardizedFileURL.path else {
            throw Failure.invalidFile
        }
        return try files.contentsOfDirectory(at:directory,includingPropertiesForKeys:nil).filter { $0.pathExtension == "meeting" }
    }

    public func save(_ record: Conversation) throws {
        guard let key else { throw Failure.locked }
        _ = try listing()
        let data = try JSONEncoder().encode(record)
        guard let sealed = try AES.GCM.seal(data,using:key).combined else { throw Failure.invalidFile }
        try sealed.write(to:url(record.id),options:.atomic)
    }

    public func load() throws -> [Conversation] {
        guard let key else { throw Failure.locked }
        unreadable = 0
        let entries = try listing()
        guard !entries.isEmpty else { return [] }
        var records: [Conversation] = []
        for file in entries {
            do {
                let flags = try file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey])
                guard flags.isRegularFile == true, flags.isSymbolicLink == false else { throw Failure.invalidFile }
                let box = try AES.GCM.SealedBox(combined:Data(contentsOf:file))
                let record = try JSONDecoder().decode(Conversation.self,from:AES.GCM.open(box,using:key))
                guard url(record.id).lastPathComponent == file.lastPathComponent else { throw Failure.invalidFile }
                records.append(record)
            } catch { unreadable += 1 }
        }
        guard !records.isEmpty else { throw Failure.invalidFile }
        return records.sorted { $0.updated > $1.updated }
    }

    public func remove(_ id: UUID) throws {
        guard key != nil else { throw Failure.locked }
        guard try listing().contains(where:{ $0.lastPathComponent == url(id).lastPathComponent }) else { throw Failure.invalidFile }
        try files.removeItem(at:url(id))
    }
}
