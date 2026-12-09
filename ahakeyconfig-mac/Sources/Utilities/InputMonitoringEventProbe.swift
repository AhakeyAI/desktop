import CoreGraphics
import Foundation

private var inputMonitoringEventProbeReceived = false

enum InputMonitoringEventProbe {
    static func run() -> Never {
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let callback: CGEventTapCallBack = { _, _, event, _ in
            if event.getIntegerValueField(.keyboardEventKeycode) == 79 {
                inputMonitoringEventProbeReceived = true
            }
            return Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: nil
        ) else {
            print("INPUT_MONITOR_TAP_CREATE_FAILED")
            exit(2)
        }

        print("INPUT_MONITOR_TAP_CREATED enabled=\(CGEvent.tapIsEnabled(tap: tap))")
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        guard let event = CGEvent(keyboardEventSource: nil, virtualKey: 79, keyDown: true) else {
            print("INPUT_MONITOR_TEST_EVENT_CREATE_FAILED")
            exit(3)
        }
        event.setIntegerValueField(.eventSourceUserData, value: 0x4148414B)
        event.post(tap: .cghidEventTap)

        let deadline = Date().addingTimeInterval(2)
        while !inputMonitoringEventProbeReceived && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
        CGEvent.tapEnable(tap: tap, enable: false)
        print(inputMonitoringEventProbeReceived ? "INPUT_MONITOR_TEST_EVENT_RECEIVED" : "INPUT_MONITOR_TEST_EVENT_NOT_RECEIVED")
        exit(inputMonitoringEventProbeReceived ? 0 : 1)
    }
}
