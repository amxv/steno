import ApplicationServices
import OSLog
import StenoCore
import Synchronization

/// Start/stop are main-actor operations. The port, source and recognizer belong to the tap thread.
nonisolated final class EventTapMonitor: @unchecked Sendable {
    private let binding: HotkeyBinding
    private let diagnostics: Bool
    private let intent: @MainActor @Sendable (HotkeyIntent) -> Void
    private let active = Atomic(false)
    private let enabled = Atomic(false)
    private let ready = DispatchSemaphore(value: 0)
    private let finished = DispatchSemaphore(value: 0)
    private let output = DispatchQueue(label: "com.amxv.steno.hotkey-output")
    private let log = Logger(subsystem: "com.amxv.steno", category: "hotkey")
    private var loop: CFRunLoop?
    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    private var recognizer: HotkeyGestureRecognizer
    @MainActor private var running = false

    init(binding: HotkeyBinding, diagnostics: Bool = false,
         intent: @escaping @MainActor @Sendable (HotkeyIntent) -> Void = { _ in }) {
        self.binding = binding
        self.diagnostics = diagnostics
        self.intent = intent
        recognizer = HotkeyGestureRecognizer(binding: binding)
    }

    var isEnabled: Bool { enabled.load(ordering: .acquiring) }
    func setDictationActive(_ value: Bool) { active.store(value, ordering: .releasing) }

    @MainActor func start() {
        guard !running, AXIsProcessTrusted() else { return }
        running = true
        let thread = Thread { self.run() }
        thread.name = "steno hotkey"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
    }

    @MainActor func stop() {
        guard running, let loop else { return }
        CFRunLoopPerformBlock(loop, CFRunLoopMode.defaultMode.rawValue) { @Sendable in
            CFRunLoopStop(CFRunLoopGetCurrent())
        }
        CFRunLoopWakeUp(loop)
        finished.wait()
        running = false
        self.loop = nil
        if diagnostics { output.sync {} }
    }

    private func run() {
        loop = CFRunLoopGetCurrent()
        install()
        let health = Timer(timeInterval: 3, repeats: true) { [self] _ in
            guard !healthy else { return }
            log.notice("Reinstalling unhealthy event tap")
            remove()
            install()
        }
        RunLoop.current.add(health, forMode: .default)
        ready.signal()
        CFRunLoopRun()
        health.invalidate()
        remove()
        finished.signal()
    }

    private var healthy: Bool {
        guard let port, let source else { return false }
        return CFMachPortIsValid(port) && CFRunLoopSourceIsValid(source) && CGEvent.tapIsEnabled(tap: port)
    }

    private func install() {
        recognizer = HotkeyGestureRecognizer(binding: binding)
        guard AXIsProcessTrusted() else { return }
        let mask: CGEventMask = [CGEventType.flagsChanged, .keyDown, .keyUp].reduce(0) { $0 | 1 << $1.rawValue }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                           eventsOfInterest: mask, callback: { _, type, event, context in
            let monitor = Unmanaged<EventTapMonitor>.fromOpaque(context!).takeUnretainedValue()
            return monitor.receive(type, event) ? nil : Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return }
        self.port = port
        source = CFMachPortCreateRunLoopSource(nil, port, 0)
        CFRunLoopAddSource(loop, source, .defaultMode)
        CGEvent.tapEnable(tap: port, enable: true)
        enabled.store(healthy, ordering: .releasing)
    }

    private func remove() {
        if let source { CFRunLoopRemoveSource(loop, source, .defaultMode) }
        if let port { CFMachPortInvalidate(port) }
        source = nil
        port = nil
        enabled.store(false, ordering: .releasing)
    }

    private func receive(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            log.notice("Event tap disabled, reason \(type.rawValue, privacy: .public)")
            recognizer = HotkeyGestureRecognizer(binding: binding)
            if let port {
                CGEvent.tapEnable(tap: port, enable: true)
                enabled.store(healthy, ordering: .releasing)
                log.notice("Event tap re-enable result \(self.isEnabled, privacy: .public)")
            }
            return false
        }
        let source = event.getIntegerValueField(.eventSourceUserData)
        guard source != HotkeyEvent.stenoSource else { return false }
        let kind: HotkeyEvent.Kind
        switch type {
        case .flagsChanged: kind = .flagsChanged
        case .keyDown: kind = .keyDown
        case .keyUp: kind = .keyUp
        default: return false
        }
        let key = HotkeyEvent(kind, code: Int(event.getIntegerValueField(.keyboardEventKeycode)),
                              flags: event.flags.rawValue, time: Double(event.timestamp) / 1e9,
                              isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0, source: source)
        let decision = recognizer.handle(key, active: active.load(ordering: .acquiring))
        if diagnostics {
            let safe = key.diagnostic
            let emitted = decision.intent
            output.async {
                print(safe)
                if let emitted { print("intent \(emitted.rawValue)") }
            }
            return false
        }
        if let emitted = decision.intent {
            DispatchQueue.main.async { [log, intent] in
                log.info("Hotkey intent \(emitted.rawValue, privacy: .public)")
                intent(emitted)
            }
        }
        return decision.swallow
    }
}
