import AppKit
import SwiftUI
import Combine
import ServiceManagement
import Security
import Engine

@main
struct CounterexampleApp: App {
    @NSApplicationDelegateAdaptor(Lifetime.self) var lifetime
    var body: some Scene { Settings { AdvisorSettings(desk:lifetime.desk,settings:lifetime.desk.models) } }
}

private final class CompanionPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

private extension Appointment {
    var menuName: String { title.split(whereSeparator:\.isWhitespace).joined(separator:" ") }
}

struct MeetingStatus: Equatable {
    let symbol, title, hint: String
    private(set) var hasMeetingName = false

    @MainActor init(desk: Desk, listening: Bool) {
        let meeting = desk.paused ? nil : desk.nextMeeting?.event ?? desk.meetingCues.first?.event
        let time = desk.nextMeeting?.remaining ?? (desk.meetingCues.first?.phase == .current ? "Now" : "Recent")
        let suffix = meeting.map { " · " + String($0.menuName.prefix(13)) + " · " + time } ?? ""
        let detail = meeting.map { " " + $0.menuName + " · " + time + ". Click the name for meetings." } ?? ""
        hasMeetingName = meeting != nil
        if listening {
            symbol = "waveform.circle.fill"
            title = " Listening" + suffix
            hint = "Counterexample is listening. Right-click to stop." + detail
        } else if desk.paused {
            symbol = "pause.circle"
            title = ""
            hint = "Counterexample · Detection paused"
        } else if desk.callPrompt != nil || desk.client != nil {
            symbol = "quote.bubble.fill"
            title = " Call" + suffix
            hint = "Counterexample · Call detected." + detail
        } else if let event = meeting {
            symbol = "calendar.badge.clock"
            let name = event.menuName
            let short = name.count > 20 ? String(name.prefix(19)) + "…" : name
            title = " " + short + " · " + time
            hint = "Counterexample · " + name + " · " + event.start.formatted(date:.abbreviated,time:.shortened) +
                " · " + time + ". Click the name for meetings. Right-click for all controls."
        } else {
            symbol = "quote.bubble.fill"
            title = ""
            hint = "Counterexample · Click to open"
        }
    }

    @MainActor func apply(to button: NSButton) {
        let icon = NSImage(systemSymbolName:symbol,accessibilityDescription:"Counterexample")
        icon?.isTemplate = true
        button.image = icon
        button.imagePosition = .imageLeading
        button.title = title
        button.toolTip = hint
        button.setAccessibilityLabel(hint)
    }

    @MainActor func hitsName(_ point: NSPoint, in button: NSButton) -> Bool {
        hasMeetingName && point.x > max(24,button.cell?.imageRect(forBounds:button.bounds).maxX ?? 0)
    }
}

// This brief, app-owned reminder never activates the workspace or requests permission.
final class MeetingReminderPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    let message = NSTextField(labelWithString:"")
    let joinButton = NSButton(title:"Join",target:nil,action:nil)
    private let desk: Desk
    private let events: [Appointment]

    init(desk: Desk, events: [Appointment]) {
        self.desk = desk
        self.events = events
        super.init(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        level = .floating
        collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]
        hidesOnDeactivate = false
        isExcludedFromWindowsMenu = true
        hasShadow = true
        isOpaque = false
        backgroundColor = .clear
        message.stringValue = events.count == 1 ? "Meeting starts soon" : "\(events.count) meetings start soon"
        message.font = .preferredFont(forTextStyle:.headline)
        let time = events.first?.start.formatted(date:.omitted,time:.shortened) ?? ""
        let detail = NSTextField(labelWithString:events.count == 1 ? "Counterexample · " + time : "Open the Counterexample calendar")
        detail.font = .preferredFont(forTextStyle:.subheadline)
        detail.textColor = .secondaryLabelColor
        let copy = NSStackView(views:[message,detail])
        copy.orientation = .vertical
        copy.alignment = .leading
        copy.spacing = 3
        if events.count == 1, let event = events.first, let label = desk.joinLabel(event) {
            joinButton.title = label
        } else { joinButton.isHidden = true }
        joinButton.target = self
        joinButton.action = #selector(join)
        let dismiss = NSButton(title:"Dismiss",target:self,action:#selector(dismissReminder))
        dismiss.image = NSImage(systemSymbolName:"xmark.circle.fill",accessibilityDescription:"Dismiss reminder")
        if dismiss.image != nil { dismiss.imagePosition = .imageOnly }
        dismiss.isBordered = false
        dismiss.contentTintColor = .secondaryLabelColor
        let row = NSStackView(views:[copy,joinButton,dismiss])
        row.spacing = 16
        row.edgeInsets = NSEdgeInsets(top:14,left:18,bottom:14,right:14)
        row.wantsLayer = true
        row.layer?.cornerRadius = 15
        row.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        setContentSize(row.fittingSize)
        contentView = row
    }

    @objc private func join() {
        guard events == desk.meetingReminder, events.count == 1, let event = events.first else { return }
        desk.join(event)
    }

    @objc private func dismissReminder() {
        if events == desk.meetingReminder { desk.meetingReminder = [] }
    }
}

@MainActor
final class Lifetime: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let desk: Desk
    override convenience init() { self.init(desk:Desk(defaults:.standard)) }
    init(desk: Desk) { self.desk = desk }
    private lazy var selectionService = SelectionService { [weak self] selection in
        guard let self else { return }
        self.desk.receive(selection)
        self.present(focus:true)
    }
    private var item: NSStatusItem!
    private var lastStatus: MeetingStatus?
    private var panel: CompanionPanel!
    private var reminder: MeetingReminderPanel?
    private var timeout: Task<Void,Never>?
    private var subscriptions = Set<AnyCancellable>()
    private var monitor: Task<Void,Never>?

    private static func buildID() -> Data? {
        var code: SecCode?, executable: SecStaticCode?, info: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code,[],&executable) == errSecSuccess, let executable,
              SecCodeCopySigningInformation(executable,[],&info) == errSecSuccess else { return nil }
        return (info as? [String:Any])?[kSecCodeInfoUnique as String] as? Data
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        item = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
        if let button = item.button {
            button.target = self
            button.action = #selector(toggle)
            button.sendAction(on:[.leftMouseUp,.rightMouseUp])
            button.setAccessibilityLabel("Counterexample")
        }
        panel = CompanionPanel(contentRect:NSRect(x:0,y:0,width:Workspace.panelWidth,height:320),
                               styleMask:[.titled,.closable,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.title = "Counterexample"
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isExcludedFromWindowsMenu = true
        panel.isMovableByWindowBackground = true
        let host = NSHostingController(rootView:Workspace(desk:desk))
        host.sizingOptions = [.preferredContentSize,.minSize,.maxSize]
        panel.contentViewController = host
        panel.delegate = self
        panel.setContentSize(host.view.fittingSize)
        let menu = NSMenu()
        let app = NSMenuItem()
        menu.addItem(app)
        let actions = NSMenu()
        actions.addItem(withTitle:"Hide window",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        actions.addItem(withTitle:"Quit Counterexample",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        app.submenu = actions
        let edit = NSMenuItem()
        menu.addItem(edit)
        let edits = NSMenu(title:"Edit")
        for (name,key,action) in [("Cut","x","cut:"),("Copy","c","copy:"),("Paste","v","paste:"),("Select All","a","selectAll:")] {
            edits.addItem(withTitle:name,action:NSSelectorFromString(action),keyEquivalent:key)
        }
        edit.submenu = edits
        NSApp.mainMenu = menu
        desk.objectWillChange.merge(with:desk.audio.objectWillChange)
            .receive(on:RunLoop.main).sink { [weak self] in self?.update() }.store(in:&subscriptions)
        desk.$meeting.map { $0.cue?.trigger }.removeDuplicates().map { _ in () }
            .merge(with:desk.models.live.$answer.filter { !$0.isEmpty }.map { _ in () })
            .receive(on:RunLoop.main).sink { [weak self] in
                guard let self, self.desk.hasLiveSuggestion, self.desk.audio.status != nil, self.desk.pinned,
                      !self.panel.isVisible else { return }
                self.desk.surface = .live
                self.present(focus:false)
            }.store(in:&subscriptions)
        desk.$callPrompt.removeDuplicates().receive(on:RunLoop.main).sink { [weak self] source in
            guard let self, let source, source == self.desk.callPrompt else { return }
            if !self.panel.isVisible { self.desk.surface = .live }
            self.present(focus:false)
        }.store(in:&subscriptions)
        desk.$meetingReminder.removeDuplicates().receive(on:RunLoop.main).sink { [weak self] events in
            guard let self, self.desk.meetingReminder == events else { return }
            self.showReminder(events)
        }.store(in:&subscriptions)
        desk.check.shortcutAvailable = selectionService.register()
        update()
        monitor = Task { await desk.monitor() }
        desk.startHistory(.local(),buildID:Self.buildID())
        desk.refreshLogin()
        let version = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "dev"
        if UserDefaults.standard.string(forKey:"lastIntroducedVersion") != version {
            UserDefaults.standard.set(version,forKey:"lastIntroducedVersion")
            DispatchQueue.main.async { [weak self] in self?.openPanel() }
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) { desk.refreshLogin() }

    private func showReminder(_ events: [Appointment]) {
        timeout?.cancel()
        reminder?.orderOut(nil)
        reminder = nil
        guard !events.isEmpty, let area = NSScreen.main?.visibleFrame else { return }
        let notice = MeetingReminderPanel(desk:desk,events:events)
        notice.setFrameTopLeftPoint(NSPoint(x:area.maxX - notice.frame.width - 16,y:area.maxY - 16))
        if panel.isVisible, notice.frame.intersects(panel.frame) {
            notice.setFrameTopLeftPoint(NSPoint(x:area.minX + 16,y:area.maxY - 16))
        }
        notice.orderFrontRegardless()
        reminder = notice
        timeout = Task { [weak desk] in
            do { try await Task.sleep(for:.seconds(15)) } catch { return }
            if desk?.meetingReminder == events { desk?.meetingReminder = [] }
        }
    }

    private func update() {
        reminder?.joinButton.isEnabled = !desk.loadingAgenda
        let status = MeetingStatus(desk:desk,listening:desk.audio.status != nil)
        guard lastStatus != status else { return }
        lastStatus = status
        if let button = item.button { status.apply(to:button) }
    }

    func statusMenu(listening: Bool) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title:String, _ action:Selector) {
            menu.addItem(withTitle:title,action:action,keyEquivalent:"").target = self
        }
        if listening { add("Stop listening",#selector(stop)) }
        let now = desk.agendaNow()
        let sections = [
            ("Now",desk.agenda.filter { $0.start <= now && now < $0.end }),
            ("Upcoming",desk.agenda.filter { now < $0.start }),
            ("Recently ended",desk.agenda.filter { $0.actionURL != nil && $0.end <= now && now < $0.end + Appointment.joinGrace })
        ]
        for (heading,events) in sections where !events.isEmpty {
            menu.addItem(.sectionHeader(title:heading))
            for event in events {
                let name = event.menuName
                let title = name.count > 48 ? String(name.prefix(47)) + "…" : name
                let label = desk.joinLabel(event)
                let row = menu.addItem(withTitle:title,action:label == nil ? nil : #selector(joinMeeting(_:)),keyEquivalent:"")
                let sameDay = Calendar.current.isDate(event.start,inSameDayAs:now)
                var time = event.start.formatted(date:sameDay ? .omitted : .abbreviated,time:.shortened)
                if event.start > now {
                    let minutes = Int(ceil(event.start.timeIntervalSince(now) / 60))
                    time += " · in " + MeetingCountdown(event:event,minutes:minutes).remaining
                }
                let action = label ?? "No link"
                row.subtitle = time
                row.badge = NSMenuItemBadge(string:action)
                row.image = NSImage(systemSymbolName:event.joinURL == nil ? "calendar" : "video",accessibilityDescription:nil)
                row.setAccessibilityLabel("\(name), \(time), \(action)")
                row.target = self
                row.representedObject = event
                row.toolTip = name
                row.isEnabled = label != nil && !desk.loadingAgenda
            }
        }
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        add("Live",#selector(openLive))
        add("Check text",#selector(openCheck))
        add("Memory",#selector(openMemory))
        add("AI settings…",#selector(openSettings))
        add(desk.paused ? "Resume call detection" : "Pause call detection",#selector(pause))
        menu.addItem(.separator())
        add("Quit Counterexample",#selector(quit))
        return menu
    }

    @objc private func joinMeeting(_ sender: NSMenuItem) {
        if let event = sender.representedObject as? Appointment { desk.join(event) }
    }

    @objc private func toggle() {
        let event = NSApp.currentEvent
        var clickedName = false
        if let event, event.type == .leftMouseUp, let button = item.button {
            let point = button.convert(event.locationInWindow,from:nil)
            clickedName = lastStatus?.hitsName(point,in:button) == true
        }
        if clickedName || event?.type == .rightMouseUp {
            item.menu = statusMenu(listening:desk.audio.status != nil)
            item.button?.performClick(nil)
            item.menu = nil
        } else if panel.isVisible && panel.attachedSheet == nil { panel.orderOut(nil) }
        else { openPanel() }
    }

    @objc private func openSettings() { openPanel(); desk.showingSettings = true }
    @objc private func openLive() { desk.surface = .live; openPanel() }
    @objc private func openCheck() { desk.surface = .check; openPanel() }
    @objc private func openMemory() { desk.surface = .memory; openPanel() }
    @objc private func openPanel() { present(focus:true) }
    @objc private func stop() { desk.audio.stop() }
    @objc private func pause() { desk.toggleDetection() }
    @objc private func quit() { NSApp.terminate(nil) }

    // SwiftUI can widen the panel while its left edge is beside the menu bar icon.
    static func visibleOrigin(_ frame: CGRect, in area: CGRect) -> CGPoint {
        CGPoint(x:max(area.minX + 8,min(frame.minX,area.maxX - frame.width - 10)),
                y:min(area.maxY - frame.height - 8,max(frame.minY,area.minY + 8)))
    }

    func windowDidResize(_ notification: Notification) {
        guard panel.isVisible, let area = panel.screen?.visibleFrame else { return }
        let origin = Self.visibleOrigin(panel.frame,in:area)
        if panel.frame.origin != origin { panel.setFrameOrigin(origin) }
    }

    private func present(focus: Bool) {
        if !panel.isVisible, let window = item.button?.window, let screen = window.screen ?? NSScreen.main {
            let area = screen.visibleFrame
            let x = max(area.minX+8,min(window.frame.midX - panel.frame.width/2,area.maxX-panel.frame.width-10))
            panel.setFrameTopLeftPoint(NSPoint(x:x,y:area.maxY-8))
        }
        if focus {
            NSApp.activate(ignoringOtherApps:true)
            panel.makeKeyAndOrderFront(nil)
        } else { panel.orderFrontRegardless() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if panel != nil { openPanel() }
        return false
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ notification: Notification) {
        desk.historyTask?.cancel()
        selectionService.unregister()
        monitor?.cancel()
        desk.stopAgenda()
        desk.cancelLookups()
        desk.audio.stop()
    }
}

extension Desk {
    func toggleDetection() {
        paused.toggle()
        detector = .init()
        if paused {
            stopAgenda()
            callPrompt = nil
            if client != nil { finishCall() }
            else { cancelLookups() }
        }
    }

    // macOS answers this over XPC. Reading it while drawing the menu blocked every update during a call.
    func refreshLogin() {
        let read = loginStatus
        Task { opensAtLogin = await Task.detached(operation:read).value }
    }

    func toggleLogin() {
        do {
            let service = SMAppService.mainApp
            if service.status == .enabled { try service.unregister() }
            else { try service.register() }
            if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            refreshLogin()
        } catch { feedback = "Check Login Items in System Settings to change startup." }
    }
}
