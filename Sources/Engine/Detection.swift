import Foundation

public struct AudioActivity {
    let bundle: String
    let input, output: Bool
    let appName: String?
    public init(bundle: String, input: Bool, output: Bool, appName: String? = nil) {
        self.bundle = bundle.lowercased()
        self.input = input
        self.output = output
        self.appName = appName
    }

    public static func call(in processes: [AudioActivity]) -> String? {
        // Only dedicated Zoom meeting helpers distinguish muted playback from desktop sounds.
        let meetingHelpers = ["us.zoom.zoommeeting","us.zoom.zoomhybridconf"]
        if processes.contains(where: { meetingHelpers.contains($0.bundle) && $0.output }) { return "Zoom" }
        let clients = [
            (["us.zoom.xos","us.zoom.zoomphone"] + meetingHelpers, "Zoom"),
            (["com.microsoft.teams2","com.microsoft.teams"], "Teams"),
            (["com.cisco.webexmeetingsapp","cisco-systems.spark","com.webex.meetingmanager"], "Webex"),
            (["com.apple.facetime"], "FaceTime"),
            (["com.tinyspeck.slackmacgap"], "Slack"), (["com.google.chrome"], "Chrome"),
            (["com.apple.safari","com.apple.webkit.gpu"], "Safari"),
            (["com.microsoft.edgemac"], "Edge"), (["company.thebrowser.browser"], "Arc"),
            (["org.mozilla.firefox"], "Firefox"), (["com.brave.browser"], "Brave")
        ]
        for (prefixes, name) in clients {
            let family = processes.filter { activity in
                prefixes.contains { activity.bundle == $0 || activity.bundle.hasPrefix($0 + ".") }
            }
            if family.contains(where: \.input) && family.contains(where: \.output) { return name }
        }
        // Unrecognized clients need both signals in a single regular app process.
        let excluded = ["com.apple.","local.counterexample.","com.obsproject.","org.audacityteam."]
        return processes.first { app in
            app.input && app.output && app.appName?.isEmpty == false &&
            !excluded.contains(where: { app.bundle.hasPrefix($0) })
        }?.appName
    }
}

public struct CallDetector {
    public enum Change: Equatable { case started(String), ended }
    public init() {}
    private var candidate: String?
    private var current: String?
    private var ignored = false
    private var rejoining = false
    private var lastSeen = Date.distantPast

    public mutating func ignoreCurrent() { ignored = current != nil }

    public mutating func sample(_ source: String?, at date: Date) -> Change? {
        defer { candidate = source }
        if let source {
            if current == source {
                if candidate == nil && date.timeIntervalSince(lastSeen) >= 12 { rejoining = true }
                lastSeen = date
                if !rejoining { return nil }
            }
            guard candidate == source else { return nil }
            rejoining = false
            current = source
            ignored = false
            lastSeen = date
            return .started(source)
        }
        guard current != nil, date.timeIntervalSince(lastSeen) >= 36 else { return nil }
        current = nil
        defer { ignored = false }
        return ignored ? nil : .ended
    }
}

public struct Appointment: Equatable {
    public let title: String
    public let start, end: Date
    public let notes: String
    public private(set) var joinURL: URL?
    public let inviteURL: URL?
    private struct Instance: Hashable {
        let uid: String
        let start, end: Date
    }
    private let instance: Instance?
    private let modified: Date?
    public var calendarUID: String? { instance?.uid }
    public var actionURL: URL? { joinURL ?? inviteURL }
    public init(title: String, start: Date, end: Date, notes: String = "", joinURL: URL? = nil,
                location: String = "", calendarInvite: String? = nil, videoLinks: [String] = [],
                calendarUID: String? = nil, modified: Date? = nil) {
        let label = Self.clean(String(title.prefix(500)))
        self.title = label.isEmpty ? "Meeting" : String(label.prefix(140))
        self.start = start
        self.end = end
        self.modified = modified
        self.instance = calendarUID.flatMap { uid in
            guard uid.utf8.count <= 1024, !uid.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return nil }
            return Instance(uid:uid,start:start,end:end)
        }
        let text = String(notes.prefix(5000))
        self.notes = Self.clean(text)
        let video = videoLinks.lazy.compactMap { URL(string:$0,encodingInvalidCharacters:false) }
            .compactMap(Self.validated).first
        self.joinURL = joinURL.flatMap(Self.validated) ?? video ?? Self.link(in:String(location.prefix(2048))) ?? Self.link(in:text)
        self.inviteURL = calendarInvite.flatMap { raw in
            guard raw.utf8.count <= 1200, let link = raw.wholeMatch(of:
                #/https://www\.google\.com/calendar/event\?eid=[A-Za-z0-9_-]{1,1024}={0,2}(?:&ctz=([A-Za-z0-9_+/-]{1,80}))?/#)
            else { return nil }
            if let zone = link.1, !TimeZone.knownTimeZoneIdentifiers.contains(String(zone)) { return nil }
            return URL(string:raw,encodingInvalidCharacters:false)
        }
    }

    // An iCalendar UID alone covers a whole series. Import only the validated
    // destination of one occurrence, never its local notes or unrelated events.
    public static func resolvingCalls(_ events: [Self], local: () -> [Self]) -> [Self] {
        var missing = Set(events.compactMap { $0.joinURL == nil ? $0.instance : nil })
        for event in events where event.joinURL != nil {
            if let key = event.instance { missing.remove(key) }
        }
        guard !missing.isEmpty else { return events }
        var copies: [Instance:[Self]] = [:]
        for copy in local() {
            guard let key = copy.instance, missing.contains(key) else { continue }
            copies[key,default:[]].append(copy)
        }
        return events.map { event in
            guard let key = event.instance, let candidates = copies[key] else { return event }
            let removed = candidates.compactMap { $0.joinURL == nil ? $0.modified : nil }.max()
            let urls = Set(candidates.compactMap { copy -> URL? in
                if let removed, (copy.modified ?? .distantPast) <= removed { return nil }
                if let updated = event.modified, let revision = copy.modified, revision < updated { return nil }
                return copy.joinURL
            })
            guard urls.count == 1 else { return event }
            var resolved = event
            resolved.joinURL = urls.first
            return resolved
        }
    }

    public static func visibleTitle(_ title: String) -> Bool {
        let value = title.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        return !["","private","private event","private appointment","busy"].contains(value)
    }

    private static func clean(_ text: String) -> String {
        text.replacingOccurrences(of:#"(?i)https?://[^\s<>"']+"#,with:"",options:.regularExpression)
            .replacingOccurrences(of:#"(?im)^.*\b(pass[ -]?code|password|meeting id|access code|meeting code|pin|dial[ -]?in|conference id|phone id|one tap mobile)\b.*$"#,with:"",options:.regularExpression)
            .trimmingCharacters(in:.whitespacesAndNewlines)
    }

    private static func link(in text: String) -> URL? {
        for match in text.matches(of:#/(?i)https?://[^\s<>"']+/#) {
            let raw = String(match.output).trimmingCharacters(in:CharacterSet(charactersIn:").,]"))
                .replacingOccurrences(of:"&amp;",with:"&")
            if let url = URL(string:raw,encodingInvalidCharacters:false), let link = validated(url) { return link }
        }
        return nil
    }

    private static func validated(_ url: URL) -> URL? {
        guard url.absoluteString.utf8.count <= 5000 else { return nil }
        // Extract one target locally. Never open the wrapper or follow a second redirect.
        if url.absoluteString.hasPrefix("https://www.google.com/url?") {
            guard let wrapper = URLComponents(url:url,resolvingAgainstBaseURL:false), wrapper.fragment == nil,
                  let items = wrapper.queryItems,
                  items.allSatisfy({ ["q","url","sa","source","ust","usg","ved","opi"].contains($0.name) })
            else { return nil }
            let targets = items.filter { $0.name == "q" || $0.name == "url" }
            guard targets.count == 1, let value = targets[0].value,
                  let target = URL(string:value,encodingInvalidCharacters:false) else { return nil }
            return direct(target)
        }
        return direct(url)
    }

    private static func direct(_ url: URL) -> URL? {
        guard let parts = URLComponents(url:url,resolvingAgainstBaseURL:false),
              parts.scheme?.lowercased() == "https", parts.port == nil, parts.fragment == nil,
              parts.user == nil, parts.password == nil, let host = parts.percentEncodedHost?.lowercased(),
              host.wholeMatch(of:#/[a-z0-9-]+(?:\.[a-z0-9-]+)+/#) != nil else { return nil }
        let path = parts.percentEncodedPath
        let allowed: Bool
        switch host {
        case "meet.google.com":
            allowed = path.wholeMatch(of:#//[a-z]{3}-[a-z]{4}-[a-z]{3}/?/#) != nil
        case "teams.microsoft.com","teams.live.com":
            allowed = path.wholeMatch(of:#//(?:meet/[0-9]+|l/meetup-join/19(?i:%3a|:)meeting_[A-Za-z0-9._=-]+(?i:%40|@)thread\.v2/0)/?/#) != nil
        case "app.slack.com":
            allowed = path.wholeMatch(of:#//huddle/T[A-Z0-9]+/[CDG][A-Z0-9]+/?/#) != nil
        case _ where host == "zoom.us" || host.hasSuffix(".zoom.us"):
            allowed = path.wholeMatch(of:#//(?:j/[0-9]{9,11}|my/[A-Za-z0-9][A-Za-z0-9._-]*)/?/#) != nil
        case _ where host == "webex.com" || host.hasSuffix(".webex.com"):
            allowed = path.wholeMatch(of:#//(?:meet|join)/[A-Za-z0-9][A-Za-z0-9._-]*/?/#) != nil ||
                (path.wholeMatch(of:#//(?:[A-Za-z0-9_-]+/)?j\.php/#) != nil &&
                 parts.queryItems?.contains { $0.name == "MTID" && $0.value?.isEmpty == false } == true)
        default: return nil
        }
        return allowed ? url : nil
    }

    public static func current(_ events: [Self], at date: Date) -> [Self] {
        schedule(events,at:date).filter { $0.start <= date }
    }

    public static let joinGrace: TimeInterval = 15 * 60

    public static func schedule(_ events: [Self], at date: Date, grace: TimeInterval = 0) -> [Self] {
        var selected: [Self] = []
        // An unlabelled copy cannot decide which of two known meetings gets its link.
        let ordered = events.filter { $0.calendarUID != nil } + events.filter { $0.calendarUID == nil }
        for item in ordered where item.start < date + 86400 && date < item.end + grace &&
            item.end > item.start && item.end.timeIntervalSince(item.start) <= 8 * 3600 {
            if let index = selected.firstIndex(where: {
                $0.title == item.title && $0.start == item.start &&
                (item.calendarUID == nil || $0.calendarUID == item.calendarUID)
            }) {
                if item.calendarUID == nil, selected.dropFirst(index + 1).contains(where: {
                    $0.title == item.title && $0.start == item.start
                }) { continue }
                let previous = selected[index]
                if (previous.end > date) != (item.end > date) {
                    if item.end > date { selected[index] = item }
                } else if previous.joinURL == nil && (item.joinURL != nil || (previous.inviteURL == nil && item.inviteURL != nil)) {
                    selected[index] = item
                }
            } else { selected.append(item) }
        }
        return selected.sorted { ($0.start,$0.title) < ($1.start,$1.title) }
    }
}
