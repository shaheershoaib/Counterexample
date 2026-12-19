import CryptoKit
import Foundation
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

public struct Conversation: Codable, Identifiable, Equatable {
    public var id = UUID()
    public var started = Date()
    public var updated = Date()
    public var title = "Untitled meeting"
    public var project: String?
    public var turns: [Turn] = []
    public var names: [Int:String] = [:]
    public var questions: [String] = []
    public var saved: [String] = []
    public init() {}

    public var projectLabel: String? {
        project.map { String($0.split(separator:":",maxSplits:1).last ?? "") }
    }

    public var voices: [Int] { Set(turns.compactMap(\.voice)).union(names.keys).sorted() }

    public func matches(_ term: String) -> Bool {
        func found(_ s: String) -> Bool { s.localizedCaseInsensitiveContains(term) }
        return term.isEmpty || found(title) || found(project ?? "") || questions.contains(where:found)
            || saved.contains(where:found) || turns.contains { found($0.text) || found($0.label(names)) }
    }
}

// Store one authenticated, atomic snapshot per meeting. No audio or source documents.
public final class HistoryStore {
    private let directory: URL
    private var key: SymmetricKey?
    private let files = FileManager.default
    public private(set) var unreadable = 0
    enum Failure: Error { case keychain, invalidFile }

    public init(directory: URL, key: SymmetricKey? = nil) {
        self.directory = directory
        self.key = key
    }

    public static func local() -> HistoryStore {
        HistoryStore(directory:URL.applicationSupportDirectory.appending(path:"Counterexample/History"))
    }

    private func encryptionKey(create: Bool) throws -> SymmetricKey {
        if let key { return key }
        var query: [String:Any] = [
            kSecClass as String:kSecClassGenericPassword,
            kSecAttrService as String:"local.counterexample.meetings.history",
            kSecAttrAccount as String:"archive-v1",
            kSecReturnData as String:true
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary,&item)
        let result: SymmetricKey
        if status == errSecSuccess, let data = item as? Data, data.count == 32 {
            result = SymmetricKey(data:data)
        } else if status == errSecItemNotFound, create {
            result = SymmetricKey(size:.bits256)
            query[kSecReturnData as String] = nil
            query[kSecValueData as String] = result.withUnsafeBytes { Data($0) }
            query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            guard SecItemAdd(query as CFDictionary,nil) == errSecSuccess else { throw Failure.keychain }
        } else { throw Failure.keychain }
        key = result
        return result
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
        let entries = try listing()
        let key = try encryptionKey(create:entries.isEmpty)
        let data = try JSONEncoder().encode(record)
        guard let sealed = try AES.GCM.seal(data,using:key).combined else { throw Failure.invalidFile }
        try sealed.write(to:url(record.id),options:.atomic)
    }

    public func load() throws -> [Conversation] {
        unreadable = 0
        let entries = try listing()
        guard !entries.isEmpty else { return [] }
        let key = try encryptionKey(create:false)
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
        guard try listing().contains(where:{ $0.lastPathComponent == url(id).lastPathComponent }) else { throw Failure.invalidFile }
        try files.removeItem(at:url(id))
    }
}
