import Foundation

public struct AudioActivity {
    let bundle: String
    let input, output: Bool
    public init(bundle: String, input: Bool, output: Bool) {
        self.bundle = bundle.lowercased()
        self.input = input
        self.output = output
    }

    public static func call(in processes: [AudioActivity]) -> String? {
        let clients = [
            ("us.zoom.xos", "Zoom"), ("com.microsoft.teams2", "Teams"), ("com.microsoft.teams", "Teams"),
            ("com.cisco.webexmeetingsapp", "Webex"), ("com.apple.facetime", "FaceTime"),
            ("com.tinyspeck.slackmacgap", "Slack"), ("com.google.chrome", "Chrome"),
            ("com.apple.safari", "Safari"), ("com.apple.webkit.gpu", "Safari"),
            ("com.microsoft.edgemac", "Edge"), ("company.thebrowser.browser", "Arc"),
            ("org.mozilla.firefox", "Firefox"), ("com.brave.browser", "Brave")
        ]
        for (prefix, name) in clients {
            let family = processes.filter { $0.bundle == prefix || $0.bundle.hasPrefix(prefix + ".") }
            if family.contains(where: \.input) && family.contains(where: \.output) { return name }
        }
        return nil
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
    public init(title: String, start: Date, end: Date, notes: String = "") {
        self.title = String(title.prefix(140))
        self.start = start
        self.end = end
        self.notes = String(notes.prefix(5000))
    }

    public static func current(_ events: [Self], at date: Date) -> [Self] {
        var selected: [Self] = []
        for item in events where item.start <= date && date < item.end && item.end.timeIntervalSince(item.start) <= 8 * 3600 {
            if !selected.contains(where: { $0.title == item.title && $0.start == item.start }) { selected.append(item) }
        }
        return selected
    }
}
