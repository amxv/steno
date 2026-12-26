import ApplicationServices
import OSLog
import StenoCore
import Synchronization

/// Start/stop are main-actor operations. The port, source and recognizer belong to the tap thread.
nonisolated final class EventTapMonitor: @unchecked Sendable {
    private var shortcuts: RecordingShortcuts
    private var capture: HotkeyCapture?
    private var captureResult: (@MainActor @Sendable (HotkeyCapture.Result) -> Void)?
    private let diagnostics: Bool
    private let quiet: Bool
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
    private var recognizer: RecordingShortcuts
    @MainActor private var running = false

    /// With `diagnostics` it prints what it hears, or with `quiet` nothing, and never holds a key back.
    init(settings: AppSettings, diagnostics: Bool = false, quiet: Bool = false,
         intent: @escaping @MainActor @Sendable (HotkeyIntent) -> Void = { _ in }) {
        shortcuts = RecordingShortcuts(settings: settings)
        self.diagnostics = diagnostics
        self.quiet = quiet
        self.intent = intent
        recognizer = shortcuts
    }

    var isEnabled: Bool { enabled.load(ordering: .acquiring) }
    func setDictationActive(_ value: Bool) { active.store(value, ordering: .releasing) }

    @MainActor private func onTap(_ action: @escaping @Sendable () -> Void) {
        guard running, let loop else { return }
        CFRunLoopPerformBlock(loop, CFRunLoopMode.defaultMode.rawValue, action)
        CFRunLoopWakeUp(loop)
    }

    @MainActor func setShortcuts(_ next: RecordingShortcuts) {
        onTap { [self] in
            shortcuts = next
            recognizer = next
        }
    }

    @MainActor func beginCapture(_ completion: @escaping @MainActor @Sendable (HotkeyCapture.Result) -> Void) {
        onTap { [self] in
            recognizer = shortcuts
            capture = HotkeyCapture()
            captureResult = completion
        }
    }

    @MainActor func cancelCapture() { onTap { [self] in finishCapture(.cancelled) } }

    private func finishCapture(_ result: HotkeyCapture.Result) {
        guard let completion = captureResult else { return }
        capture = nil
        captureResult = nil
        DispatchQueue.main.async { completion(result) }
    }

    @MainActor func start() {
        guard !running, !Places.current.isTestCopy, AXIsProcessTrusted() else { return }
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
        recognizer = shortcuts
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
        finishCapture(.cancelled)
        if let source { CFRunLoopRemoveSource(loop, source, .defaultMode) }
        if let port { CFMachPortInvalidate(port) }
        source = nil
        port = nil
        enabled.store(false, ordering: .releasing)
    }

    private func receive(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            finishCapture(.cancelled)
            log.notice("Event tap disabled, reason \(type.rawValue, privacy: .public)")
            recognizer = shortcuts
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
        if capture != nil {
            if let result = capture?.handle(key) { finishCapture(result) }
            return true
        }
        let decision = recognizer.handle(key, active: active.load(ordering: .acquiring))
        if diagnostics {
            guard !quiet else { return false }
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
