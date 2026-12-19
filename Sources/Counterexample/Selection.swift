import AppKit
import ApplicationServices
import Carbon.HIToolbox

struct Selection {
    static let limit = 16_000
    static let shortcut = "⌃⌥⌘C"
    let text: String?
    let notice: String?

    static func read(allowed: Bool, secure: Bool, value: () -> String?) -> Selection {
        func unavailable(_ reason: String) -> Selection { Selection(text:nil,notice:reason) }
        guard !secure else { return unavailable("Protected input. Choose non-sensitive text in another field.") }
        guard allowed else { return unavailable("Allow Accessibility for the shortcut, or use Services → Check with Counterexample.") }
        guard let raw = value(), !raw.isEmpty else { return unavailable("No readable selection. Select text and try again, or paste it here.") }
        guard raw.utf8.count <= limit else { return unavailable("Choose a shorter selection, up to 16 KB.") }
        let text = raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !text.isEmpty else { return unavailable("Select some text first.") }
        return Selection(text:text,notice:nil)
    }

    // Called once by the shortcut while the originating app still has focus.
    static func focused() -> Selection {
        let secure = IsSecureEventInputEnabled()
        guard !secure, AXIsProcessTrusted() else { return read(allowed:false,secure:secure) { nil } }
        func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
            var result: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element,name as CFString,&result) == .success else { return nil }
            return result
        }
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system,0.35)
        guard let ref = attribute(system,kAXFocusedUIElementAttribute), CFGetTypeID(ref) == AXUIElementGetTypeID()
        else { return read(allowed:true,secure:false) { nil } }
        let element = ref as! AXUIElement
        AXUIElementSetMessagingTimeout(element,0.35)
        let protected = attribute(element,kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole
        return read(allowed:true,secure:protected) {
            attribute(element,kAXSelectedTextAttribute) as? String
        }
    }
}

@MainActor
final class SelectionService: NSObject {
    private let deliver: (Selection) -> Void
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?

    init(deliver: @escaping (Selection) -> Void) { self.deliver = deliver }

    @objc func checkSelection(_ pasteboard: NSPasteboard, userData: String?,
                              error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let selection = Selection.read(allowed:true,secure:IsSecureEventInputEnabled()) {
            pasteboard.string(forType:.string)
        }
        deliver(selection)
    }

    func register() -> Bool {
        NSApp.servicesProvider = self
        NSUpdateDynamicServices()
        let target = GetApplicationEventTarget()
        var type = EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(target,{ _, event, context in
            var key = EventHotKeyID()
            guard let context, let event,
                  GetEventParameter(event,UInt32(kEventParamDirectObject),UInt32(typeEventHotKeyID),
                                    nil,MemoryLayout<EventHotKeyID>.size,nil,&key) == noErr,
                  key.signature == 0x4345584D, key.id == 1 else { return OSStatus(eventNotHandledErr) }
            let service = Unmanaged<SelectionService>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { service.deliver(Selection.focused()) }
            return noErr
        },1,&type,Unmanaged.passUnretained(self).toOpaque(),&handler)
        guard status == noErr else { return false }
        return RegisterEventHotKey(UInt32(kVK_ANSI_C),UInt32(controlKey | optionKey | cmdKey),
                                   EventHotKeyID(signature:0x4345584D,id:1),target,0,&hotKey) == noErr
    }

    func unregister() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
        NSApp.servicesProvider = nil
    }
}
