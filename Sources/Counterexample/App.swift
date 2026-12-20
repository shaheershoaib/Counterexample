import AppKit
import SwiftUI
import Combine
import ServiceManagement

@main
struct CounterexampleApp: App {
    @NSApplicationDelegateAdaptor(Lifetime.self) var lifetime
    var body: some Scene { Settings { AdvisorSettings(desk:lifetime.desk,settings:lifetime.desk.models) } }
}

private final class CompanionPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor
final class Lifetime: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let desk = Desk(defaults:.standard)
    private lazy var selectionService = SelectionService { [weak self] selection in
        guard let self else { return }
        self.desk.receive(selection)
        self.present(focus:true)
    }
    private var item: NSStatusItem!
    private var panel: CompanionPanel!
    private var subscriptions = Set<AnyCancellable>()
    private var monitor: Task<Void,Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        desk.openHistory(.local())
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
        desk.check.shortcutAvailable = selectionService.register()
        update()
        monitor = Task { await desk.monitor() }
        let version = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "dev"
        if UserDefaults.standard.string(forKey:"lastIntroducedVersion") != version {
            UserDefaults.standard.set(version,forKey:"lastIntroducedVersion")
            DispatchQueue.main.async { [weak self] in self?.openPanel() }
        }
    }

    private func update() {
        let active = desk.audio.status != nil
        let name = active ? "waveform.circle.fill" : desk.paused ? "pause.circle" : "quote.bubble.fill"
        let icon = NSImage(systemSymbolName:name,accessibilityDescription:"Counterexample")
        icon?.isTemplate = true
        item.button?.image = icon
        item.button?.imagePosition = .imageLeading
        item.button?.title = active ? " Listening" : desk.callPrompt != nil || desk.client != nil ? " Call" : ""
        item.button?.toolTip = active ? "Counterexample is listening. Right-click to stop." :
            desk.paused ? "Counterexample · Detection paused" : "Counterexample · Click to open"
    }

    @objc private func toggle() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            let menu = NSMenu()
            func add(_ title:String, _ action:Selector) {
                menu.addItem(withTitle:title,action:action,keyEquivalent:"").target = self
            }
            add("Live",#selector(openLive))
            add("Check text",#selector(openCheck))
            add("Memory",#selector(openMemory))
            add("AI settings…",#selector(openSettings))
            if desk.audio.status != nil { add("Stop listening",#selector(stop)) }
            add(desk.paused ? "Resume call detection" : "Pause call detection",#selector(pause))
            menu.addItem(.separator())
            add("Quit Counterexample",#selector(quit))
            item.menu = menu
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

    func toggleLogin() {
        do {
            let service = SMAppService.mainApp
            if service.status == .enabled { try service.unregister() }
            else { try service.register() }
            if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            objectWillChange.send()
        } catch { feedback = "Check Login Items in System Settings to change startup." }
    }
}
