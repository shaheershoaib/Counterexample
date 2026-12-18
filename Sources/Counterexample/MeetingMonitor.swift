import CoreAudio
import Engine
import EventKit
import Foundation

// Only process metadata is read here. No device or capture stream is opened.
enum MeetingMonitor {
    private static func read(_ object: AudioObjectID, _ property: AudioObjectPropertySelector,
                             _ count: inout UInt32, _ data: UnsafeMutableRawPointer?) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: property, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        if let data { return AudioObjectGetPropertyData(object, &address, 0, nil, &count, data) == noErr }
        return AudioObjectGetPropertyDataSize(object, &address, 0, nil, &count) == noErr
    }

    static func activeClient() -> String? {
        let system = AudioObjectID(kAudioObjectSystemObject)
        let list = kAudioHardwarePropertyProcessObjectList
        var bytes: UInt32 = 0
        guard read(system, list, &bytes, nil), bytes > 0 else { return nil }
        var processes = [AudioObjectID](repeating: 0, count: Int(bytes) / 4)
        guard processes.withUnsafeMutableBytes({ read(system, list, &bytes, $0.baseAddress) }) else { return nil }
        let clients: [AudioActivity] = processes.compactMap { process in
            func flag(_ property: AudioObjectPropertySelector) -> Bool {
                var size: UInt32 = 4, value: UInt32 = 0
                return read(process, property, &size, &value) && value == 1
            }
            let input = flag(kAudioProcessPropertyIsRunningInput)
            let output = flag(kAudioProcessPropertyIsRunningOutput)
            guard input || output else { return nil }
            var bundle: Unmanaged<CFString>?
            var size = UInt32(MemoryLayout.size(ofValue: bundle))
            guard read(process, kAudioProcessPropertyBundleID, &size, &bundle), let bundle else { return nil }
            return AudioActivity(bundle: bundle.takeRetainedValue() as String, input: input, output: output)
        }
        return AudioActivity.call(in: clients)
    }

    static func localEvents(at now: Date) -> [Appointment] {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return [] }
        let store = EKEventStore()
        let predicate = store.predicateForEvents(withStart: now.addingTimeInterval(-120), end: now.addingTimeInterval(120), calendars: nil)
        return store.events(matching: predicate).compactMap { event in
            guard !event.isAllDay, event.status != .canceled, event.availability != .free,
                  !(event.attendees ?? []).contains(where: { $0.isCurrentUser && $0.participantStatus == .declined }),
                  let title = event.title else { return nil }
            return Appointment(title: title, start: event.startDate, end: event.endDate, notes: event.notes ?? "")
        }
    }
}
